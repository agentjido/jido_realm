defmodule Jido.Realm.Host.ProfileTest do
  use ExUnit.Case, async: true

  alias Jido.Realm.Host
  alias Jido.Realm.Host.{Error, Snapshot}
  alias Jido.Realm.TestSupport.AppConfig

  @moduletag :tmp_dir

  setup %{tmp_dir: root} do
    image = System.get_env("JIDO_SANDBOX_IMAGE", "alpine:latest")
    store_name = AppConfig.unique("reports")
    common = %{policy: :full_access, store: store_name}

    profiles = %{
      memory: Map.merge(common, %{provider: :memory, require: %{isolation: :mediated}}),
      read_only: Map.merge(common, %{provider: :memory, policy: :read_only}),
      network_mismatch:
        Map.merge(common, %{provider: :memory, require: %{isolation: :container}}),
      docker:
        Map.merge(common, %{
          provider: :docker,
          image: image,
          require: %{isolation: :container, network: :disabled}
        })
    }

    # Each test registers its own profile and store names.
    names = Map.new(profiles, fn {name, _} -> {name, AppConfig.unique(name)} end)
    AppConfig.put(:profiles, Map.new(profiles, fn {name, profile} -> {names[name], profile} end))
    store = Path.join(root, "reports")
    AppConfig.put(:stores, %{store_name => store})
    %{store: store, profiles: names}
  end

  test "the memory facade accepts literal argv, restores a snapshot, and deduplicates identical saves",
       %{profiles: profiles} do
    snapshot = report(profiles.memory)
    assert {:ok, ^snapshot} = Snapshot.parse(Jason.decode!(Jason.encode!(snapshot)))

    with_workspace(profiles.memory, snapshot, fn ws ->
      assert {:ok, "report\n"} = Host.read(ws, "reports/output data.txt")
      assert {:ok, []} = Host.list(ws, "empty")
      assert {:ok, ^snapshot} = Host.save(ws)
    end)
  end

  test "invalid profile options fail closed and a read-only restore denies changes",
       %{profiles: profiles} do
    assert {:error, %Error{code: :unknown_profile}} =
             Host.open(profile: AppConfig.unique(:missing))

    assert {:error, %Error{code: :invalid_input}} =
             Host.open(profile: profiles.memory, policy: :read_only)

    assert {:error, %Error{code: :unsupported_capability}} =
             Host.open(profile: profiles.network_mismatch)

    assert {:error, %Error{code: :invalid_input}} = Host.open(from: %{})
    snapshot = report(profiles.memory)

    with_workspace(profiles.read_only, snapshot, fn ws ->
      assert {:ok, "report\n"} = Host.read(ws, "reports/output data.txt")
      assert {:error, %Error{code: :policy_denied}} = Host.write(ws, "forbidden", "no")

      assert {:error, %Error{code: :policy_denied}} =
               Host.run(ws, ["cat", "reports/input data.txt"])

      assert {:error, %Error{code: :policy_denied}} = Host.save(ws)
    end)
  end

  test "the Realm application configuration selects the current host profile",
       %{profiles: profiles} do
    AppConfig.put(:profiles, %{profiles.memory => %{provider: :memory, policy: :read_only}})

    with_workspace(profiles.memory, nil, fn ws ->
      assert {:error, %Error{code: :policy_denied}} = Host.write(ws, "forbidden", "no")
    end)
  end

  test "a damaged snapshot fails validation before open", %{store: store, profiles: profiles} do
    snapshot = report(profiles.memory)
    File.write!(Path.join(store, snapshot.digest), "corrupt")

    assert {:error, %Error{code: :invalid_snapshot}} =
             Host.open(profile: profiles.memory, from: snapshot)
  end

  test "a running command reserves the tree until it ends", %{profiles: profiles} do
    with_workspace(profiles.memory, nil, fn ws ->
      notify = {self(), make_ref()}
      {_, ref} = notify

      run =
        Task.async(fn ->
          Host.run(ws, ["sleep", "30"], timeout_ms: 60_000, notify_start: notify)
        end)

      assert_receive {:workspace_command_started, ^ref, id}
      assert {:error, %Error{code: :busy}} = Host.save(ws)
      assert {:error, %Error{code: :busy}} = Host.write(ws, "busy.txt", "no")
      assert :ok = Host.cancel(ws, id)
      assert {:ok, %{exit_status: nil}} = Task.await(run)
      assert {:ok, %{kind: "snapshot"}} = Host.save(ws)
    end)
  end

  if System.get_env("JIDO_SANDBOX_DOCKER") != "1" do
    @tag skip: "Set JIDO_SANDBOX_DOCKER=1 to check the shared facade on Docker"
  end

  @tag :integration
  test "the same workflow and snapshot run on memory and Docker", %{profiles: profiles} do
    memory = report(profiles.memory)
    assert ^memory = report(profiles.docker)

    with_workspace(profiles.docker, memory, fn ws ->
      assert {:ok, "report\n"} = Host.read(ws, "reports/output data.txt")
      assert {:ok, []} = Host.list(ws, "empty")

      assert {:ok, %{exit_status: 0, output: "report\n"}} =
               Host.run(ws, ["cat", "output data.txt"], cwd: "reports")
    end)
  end

  defp with_workspace(profile, snapshot, fun) do
    opts = if snapshot, do: [profile: profile, from: snapshot], else: [profile: profile]
    assert {:ok, ws} = Host.open(opts)

    try do
      fun.(ws)
    after
      assert :ok = Host.close(ws)
    end
  end

  defp report(profile) do
    with_workspace(profile, nil, fn ws ->
      assert :ok = Host.mkdir(ws, "reports")
      assert :ok = Host.mkdir(ws, "empty")
      assert :ok = Host.write(ws, "reports/input data.txt", "report\n")

      assert {:ok, %{exit_status: 0}} =
               Host.run(ws, ["cp", "input data.txt", "output data.txt"], cwd: "reports")

      assert {:ok, "report\n"} = Host.read(ws, "reports/output data.txt")
      assert {:ok, snapshot} = Host.save(ws)
      snapshot
    end)
  end
end
