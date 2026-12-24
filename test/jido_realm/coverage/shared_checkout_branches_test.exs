defmodule Jido.Realm.Coverage.SharedCheckoutBranchesTest do
  use ExUnit.Case, async: true

  alias Jido.Realm.Host
  alias Jido.Realm.Provider.SharedCheckout
  alias Jido.Realm.Runner

  defmodule UnknownWrites do
    @moduledoc false
    # A provider that cannot confirm whether a write stopped.
    @behaviour Jido.Realm.Host.Provider

    @impl true
    def provision(_lease, _settings, _capture), do: {:ok, :tree, %{tree_access: :read_write}}

    @impl true
    def file(_tree, _request), do: {:error, :quiescence_unknown}

    @impl true
    def run(_tree, _command), do: {:error, :start_failed}

    @impl true
    def capture(_tree, _budget), do: {:error, :operation_failed}

    @impl true
    def release(_lease, _options), do: :ok
  end

  # A disposable local profile stands in for the Docker tree. /bin/echo plays
  # the Bash executable, so each run reports the argv it received.
  defp open(policy) do
    profile =
      if policy == :full_access,
        do: %{provider: :local, policy: policy, tools: ["/bin/echo"]},
        else: %{provider: :local, policy: policy}

    {:ok, workspace} = Host.open(profile: profile)
    on_exit(fn -> Host.close(workspace) end)
    workspace
  end

  defp handle(workspace, overrides \\ %{}) do
    Map.merge(
      %{
        workspace: workspace,
        bash: "/bin/echo",
        check_files: [],
        image: "bash:5.2",
        writable: true
      },
      overrides
    )
  end

  defp request(entrypoint, opts \\ []) do
    {:ok, request} = Runner.request(:bash, entrypoint, opts)
    request
  end

  defp check(entrypoint, extra \\ %{}) do
    Map.merge(
      %{kind: :check, entrypoint: entrypoint, cwd: ".", args: [], timeout_ms: 2_000},
      extra
    )
  end

  test "open rejects options that are not a keyword list" do
    assert SharedCheckout.open(%{profile: :build}) == {:error, :invalid_workspace_binding}
  end

  @tag :tmp_dir
  test "open maps a host open error to its code", %{tmp_dir: dir} do
    profile = %{provider: :docker, image: "bash:5.2", checkout: dir, policy: :read_only}

    assert SharedCheckout.open(profile: profile, from: "snapshot-1") ==
             {:error, :checkout_restore_unsupported}
  end

  test "save maps a missing snapshot store to its error code" do
    workspace = open(:full_access)

    assert SharedCheckout.save(%{binding: {SharedCheckout, handle(workspace)}}, nil) ==
             {:error, :snapshot_store_unconfigured}
  end

  test "a file operation the policy denies reports permission_denied" do
    workspace = open(:read_only)

    assert SharedCheckout.run(handle(workspace), :create, "notes.txt", "text") ==
             {:error, :permission_denied}
  end

  test "a file operation on a fenced workspace reports an unknown outcome" do
    profile = %{provider: {UnknownWrites, %{}}, policy: :full_access}
    {:ok, workspace} = Host.open(profile: profile)
    on_exit(fn -> Host.close(workspace) end)

    assert {:error, %Host.Error{code: :quiescence_unknown}} =
             Host.write(workspace, "notes.txt", "text")

    assert SharedCheckout.run(handle(workspace), :read, "notes.txt", nil) == {:error, :unknown}
  end

  test "a read-only handle runs an entrypoint without the write grant" do
    workspace = open(:full_access)
    handle = handle(workspace, %{writable: false})

    assert SharedCheckout.execute(handle, request("build.sh", args: ["fast"]), [:read]) ==
             {:ok,
              %{
                status: :succeeded,
                exit_code: 0,
                output: "./build.sh fast\n",
                truncated: false,
                published: []
              }}
  end

  test "a run the profile policy denies reports permission_denied" do
    workspace = open(:workspace_write)

    assert SharedCheckout.execute(handle(workspace), request("build.sh"), :all) ==
             {:error, :permission_denied}
  end

  test "a run on a closed workspace reports an unknown outcome" do
    workspace = open(:full_access)
    :ok = Host.close(workspace)

    assert SharedCheckout.execute(handle(workspace), request("build.sh"), :all) ==
             {:error, :unknown}
  end

  test "a check needs declared check files" do
    workspace = open(:full_access)

    assert SharedCheckout.execute(handle(workspace), check("test.sh"), :all) ==
             {:error, :unchecked_source}
  end

  test "a check reports a missing check file" do
    workspace = open(:full_access)
    handle = handle(workspace, %{check_files: ["test.sh"]})

    assert SharedCheckout.execute(handle, check("test.sh"), :all) == {:error, :not_found}
  end

  test "a check rejects a source reference that no longer matches the files" do
    workspace = open(:full_access)
    handle = handle(workspace, %{check_files: ["test.sh"]})
    :ok = SharedCheckout.run(handle, :create, "test.sh", "exit 0\n")

    assert SharedCheckout.execute(handle, check("test.sh", %{source_ref: "stale"}), :all) ==
             {:error, :stale_source}
  end

  test "a passing check reports its source reference and tree revision" do
    workspace = open(:full_access)
    handle = handle(workspace, %{check_files: ["test.sh"]})
    :ok = SharedCheckout.run(handle, :create, "test.sh", "exit 0\n")

    assert {:ok, result} = SharedCheckout.execute(handle, check("test.sh"), :all)
    assert %{status: :succeeded, exit_code: 0, output: "./test.sh\n"} = result
    assert {:ok, result.tree_revision} == Host.realm_revision(workspace)

    assert SharedCheckout.execute(
             handle,
             check("test.sh", %{source_ref: result.source_ref}),
             :all
           ) ==
             {:ok, result}
  end
end
