defmodule Jido.Realm.Coverage.ProfileSessionBranchesTest do
  use ExUnit.Case, async: true

  alias Jido.Realm.Host.{Profile, ProfileSession}

  defmodule KilledOnProvision do
    @moduledoc false
    # Kills the session process during provision.
    @behaviour Jido.Realm.Host.Provider

    @impl true
    def provision(_lease, _settings, _capture), do: Process.exit(self(), :kill)

    @impl true
    def release(lease, options) do
      send(options.test, {:released, lease.id})
      :ok
    end

    @impl true
    def file(_, _), do: {:error, :operation_failed}

    @impl true
    def run(_, _), do: {:error, :start_failed}

    @impl true
    def capture(_, _), do: {:error, :operation_failed}
  end

  defmodule BlockingReads do
    @moduledoc false
    # Blocks each read in the session process until it receives :continue.
    @behaviour Jido.Realm.Host.Provider

    @impl true
    def provision(_lease, settings, _capture),
      do: {:ok, settings.options, %{tree_access: :read_write}}

    @impl true
    def file(%{test: test}, {:read, _, _}) do
      send(test, {:reading, self()})
      receive do: (:continue -> {:ok, "notes"})
    end

    def file(%{test: test}, request) do
      send(test, {:file, request})
      :ok
    end

    @impl true
    def run(_, _), do: {:error, :start_failed}

    @impl true
    def capture(_, _), do: {:error, :operation_failed}

    @impl true
    def release(_, _), do: :ok
  end

  defp workspace_id, do: "workspace-#{System.unique_integer([:positive])}"

  defp start_memory(policy \\ :full_access) do
    {:ok, profile} = Profile.fetch(%{provider: :memory, policy: policy})

    assert {:ok, {:profile, {pid, release} = handle}} =
             ProfileSession.start({workspace_id(), self(), profile, nil, nil}, 5_000)

    on_exit(fn -> ProfileSession.close(handle, 5_000) end)
    {pid, release}
  end

  test "start reports cleanup_unconfirmed when the session dies during open" do
    {:ok, profile} =
      Profile.fetch(%{provider: {KilledOnProvision, %{test: self()}}, policy: :full_access})

    assert ProfileSession.start({workspace_id(), self(), profile, nil, nil}, 5_000) ==
             {:error, :cleanup_unconfirmed}

    assert_receive {:released, "lease-" <> _}, 5_000
  end

  test "aborting an upload that is not active succeeds without changing the session" do
    {pid, _} = start_memory()

    assert ProfileSession.call(pid, {:upload, make_ref(), :abort}) == :ok
    assert {:ok, %{phase: :ready}} = ProfileSession.call(pid, :info)
  end

  test "an upload action without an active upload reports closed" do
    {pid, _} = start_memory()

    assert ProfileSession.call(pid, {:upload, make_ref(), :commit}) == {:error, :closed}
    assert ProfileSession.call(pid, {:upload, make_ref(), {:chunk, "x"}}) == {:error, :closed}
  end

  test "find requires read permission" do
    {pid, _} = start_memory([:write])

    assert ProfileSession.call(pid, {:profile_find, ".", "needle"}) ==
             {:error, {:policy_denied, :read}}
  end

  test "an unknown request reports unsupported_capability" do
    {pid, _} = start_memory()

    assert ProfileSession.call(pid, {:compact, "."}) == {:error, :unsupported_capability}
  end

  test "save without a configured store reports snapshot_store_unconfigured" do
    {pid, _} = start_memory()

    assert ProfileSession.call(pid, :save) == {:error, :snapshot_store_unconfigured}
  end

  test "close with an expired deadline reports cleanup_unconfirmed and still releases" do
    {pid, release} = start_memory()
    monitor = Process.monitor(pid)

    assert ProfileSession.call(pid, {:close, System.monotonic_time(:millisecond) - 1}) ==
             {:error, :cleanup_unconfirmed}

    assert_receive {:DOWN, ^monitor, :process, ^pid, :normal}, 5_000
    assert :atomics.get(release, 1) == 1
  end

  test "a commit sent by an upload client that has since exited is not published" do
    test = self()

    {:ok, profile} =
      Profile.fetch(%{provider: {BlockingReads, %{test: test}}, policy: :full_access})

    assert {:ok, {:profile, {pid, _} = handle}} =
             ProfileSession.start({workspace_id(), self(), profile, nil, nil}, 5_000)

    on_exit(fn -> ProfileSession.close(handle, 5_000) end)

    client =
      spawn(fn ->
        {:ok, ref} = ProfileSession.call(pid, {:begin_upload, "out.txt"})
        :ok = ProfileSession.call(pid, {:upload, ref, {:chunk, "draft"}})
        send(test, :uploading)

        # Send the commit as a raw call and exit without waiting for the reply.
        receive do
          :commit -> send(pid, {:"$gen_call", {self(), make_ref()}, {:upload, ref, :commit}})
        end
      end)

    client_monitor = Process.monitor(client)
    assert_receive :uploading, 5_000
    assert_receive {:file, {:check_write, "out.txt"}}

    # A read is allowed during an upload and holds the session until :continue.
    reader = Task.async(fn -> ProfileSession.call(pid, {:profile_file, :read, ["notes.txt"]}) end)
    assert_receive {:reading, ^pid}, 5_000

    send(client, :commit)
    assert_receive {:DOWN, ^client_monitor, :process, ^client, :normal}, 5_000
    send(pid, :continue)

    assert Task.await(reader) == {:ok, "notes"}
    assert {:ok, %{phase: :ready}} = ProfileSession.call(pid, :info)
    refute_received {:file, {:write, _, _, _}}
  end

  test "a session stops without a provider when its opener exits before open" do
    {:ok, profile} = Profile.fetch(%{provider: :memory, policy: :full_access})
    opener = spawn(fn -> receive do: (:stop -> :ok) end)
    release = :atomics.new(1, signed: false)
    deadline = System.monotonic_time(:millisecond) + 5_000
    args = {workspace_id(), self(), profile, nil, opener, deadline, release}

    # start_monitor monitors atomically, so an early exit keeps its reason.
    assert {:ok, {pid, monitor}} = :gen_server.start_monitor(ProfileSession, args, [])
    send(opener, :stop)

    assert_receive {:DOWN, ^monitor, :process, ^pid, :normal}, 5_000
    assert :atomics.get(release, 1) == 0
  end
end
