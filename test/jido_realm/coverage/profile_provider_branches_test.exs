defmodule Jido.Realm.Coverage.ProfileProviderBranchesTest do
  use ExUnit.Case, async: true

  alias Jido.Realm.Host.{CommandIO, Entry, InfrastructureRef, Profile, ProfileProvider}
  alias Jido.VFS.Capture

  defmodule Scripted do
    @moduledoc false
    # Returns the reply stored under each callback name in its options map.
    @behaviour Jido.Realm.Host.Provider

    @impl true
    def provision(_lease, settings, _capture) do
      Map.get(settings.options, :provision, {:ok, settings.options, %{tree_access: :read_write}})
    end

    @impl true
    def file(options, request), do: reply(options, :file, request)

    @impl true
    def run(options, command), do: reply(options, :run, command)

    @impl true
    def capture(options, budget), do: reply(options, :capture, budget)

    @impl true
    def release(lease, options) do
      send(options.test, {:released, lease.id})
      :ok
    end

    defp reply(options, callback, request) do
      send(options.test, {callback, request})

      case Map.fetch!(options, callback) do
        reply when is_function(reply, 1) -> reply.(request)
        reply -> reply
      end
    end
  end

  defp scope(infrastructure \\ nil) do
    %{
      id: "workspace-#{System.unique_integer([:positive])}",
      owner: self(),
      opener: self(),
      deadline: System.monotonic_time(:millisecond) + 5_000,
      infrastructure: infrastructure,
      confirmation: :atomics.new(1, signed: false)
    }
  end

  defp profile(options, extra \\ %{}) do
    {:ok, profile} =
      Profile.fetch(
        Map.merge(
          %{provider: {Scripted, Map.put(options, :test, self())}, policy: :full_access},
          extra
        )
      )

    profile
  end

  defp open_custom(options) do
    assert {:ok, {:custom, Scripted, _, _} = provider, _} =
             ProfileProvider.open(profile(options), nil, scope())

    provider
  end

  defp open_memory do
    {:ok, profile} = Profile.fetch(%{provider: :memory, policy: :full_access})
    assert {:ok, {:memory, workspace} = provider, _} = ProfileProvider.open(profile, nil, scope())
    on_exit(fn -> ProfileProvider.close(provider) end)
    {provider, workspace}
  end

  # Runs the call while the lifetime is suspended, then kills the lifetime
  # so the pending call exits with :killed.
  defp call_while_lifetime_dies({:memory, workspace}, fun) do
    lifetime = workspace.lifetime
    :ok = :sys.suspend(lifetime)
    task = Task.async(fun)
    wait_for_message(lifetime)
    Process.exit(lifetime, :kill)
    Task.await(task)
  end

  defp wait_for_message(pid) do
    case Process.info(pid, :message_queue_len) do
      {:message_queue_len, 0} ->
        Process.sleep(5)
        wait_for_message(pid)

      {:message_queue_len, _} ->
        :ok
    end
  end

  describe "open with a custom provider" do
    test "rejects capabilities that do not match the schema and releases the lease" do
      options = %{provision: {:ok, :environment, %{tree_access: :sideways}}}

      assert ProfileProvider.open(profile(options), nil, scope()) == {:error, :provider_failed}
      assert_receive {:released, _}
    end

    test "rejects an unconfirmed environment when the open requires infrastructure" do
      {:ok, reference} = InfrastructureRef.new("machines", "machine-1")
      options = %{provision: {:ok, :environment, %{tree_access: :read_write}}}
      profile = profile(options, %{infrastructure: "machines"})

      assert ProfileProvider.open(profile, nil, scope(reference)) ==
               {:error, :infrastructure_mismatch}

      assert_receive {:released, _}
    end

    test "rejects a confirmed infrastructure reference that the open did not request" do
      {:ok, reference} = InfrastructureRef.new("machines", "machine-1")
      options = %{provision: {:ok, :environment, %{tree_access: :read_write}, reference}}

      assert ProfileProvider.open(profile(options), nil, scope()) ==
               {:error, :infrastructure_mismatch}

      assert_receive {:released, _}
    end

    test "passes through an unsupported capability reported by provision" do
      options = %{provision: {:error, {:unsupported_capability, :gpu}}}

      assert ProfileProvider.open(profile(options), nil, scope()) ==
               {:error, {:unsupported_capability, :gpu}}

      assert_receive {:released, _}
    end
  end

  describe "file with a custom provider" do
    test "passes through an unsupported capability from a write" do
      provider = open_custom(%{file: {:error, {:unsupported_capability, :mkdir}}})

      assert ProfileProvider.file(provider, :mkdir, ["reports"]) ==
               {:error, {:unsupported_capability, :mkdir}}

      assert_receive {:file, {:mkdir, "reports"}}
    end

    test "reports an unexpected write reply as quiescence_unknown" do
      provider = open_custom(%{file: {:ok, :unexpected}})

      assert ProfileProvider.file(provider, :delete, ["notes.txt"]) ==
               {:error, :quiescence_unknown}
    end

    test "reports an unexpected read reply as operation_failed" do
      provider = open_custom(%{file: {:error, "not an atom"}})

      assert ProfileProvider.file(provider, :read, ["notes.txt"]) == {:error, :operation_failed}
      assert_receive {:file, {:read, "notes.txt", :infinity}}
    end

    test "lists a directory without a limit and sorts the entries by path" do
      entries = [%Entry{path: "b.txt", kind: :file}, %Entry{path: "a.txt", kind: :file}]
      provider = open_custom(%{file: {:ok, entries}})

      assert ProfileProvider.file(provider, :list, ["."]) ==
               {:ok, [%Entry{path: "a.txt", kind: :file}, %Entry{path: "b.txt", kind: :file}]}

      assert_receive {:file, {:list, ".", :infinity}}
    end

    test "rejects a bounded read reply over its byte limit" do
      provider = open_custom(%{file: {:ok, "0123456789"}})

      assert ProfileProvider.file(provider, :read, ["notes.txt", 4]) ==
               {:error, :discovery_byte_limit}

      assert_receive {:file, {:read, "notes.txt", 4}}
    end

    test "rejects a chunk read reply longer than the requested count" do
      provider = open_custom(%{file: {:ok, "0123456789"}})

      assert ProfileProvider.file(provider, :read, ["notes.txt", 2, 3]) ==
               {:error, :operation_failed}

      assert_receive {:file, {:read, "notes.txt", 2, 3}}
    end
  end

  test "append_upload copies a sub-binary chunk into the stage" do
    {provider, _} = open_memory()
    source = :crypto.strong_rand_bytes(1_000)
    chunk = binary_part(source, 100, 200)
    assert :binary.referenced_byte_size(chunk) == 1_000

    assert {:ok, {[], [stored], 1}} = ProfileProvider.append_upload(provider, {[], [], 0}, chunk)
    assert stored == chunk
    assert :binary.referenced_byte_size(stored) == 200
  end

  test "find stops when a custom listing exceeds the entry budget" do
    entries = [%Entry{path: "a.txt", kind: :file}, %Entry{path: "b.txt", kind: :file}]
    provider = open_custom(%{file: {:ok, entries}})

    assert ProfileProvider.find(provider, ".", nil, %{max_entries: 1}) ==
             {:error, :discovery_entry_limit}

    assert_receive {:file, {:list, ".", 1}}
  end

  test "capture reports an unexpected custom reply as operation_failed" do
    provider = open_custom(%{capture: {:ok, %{entries: %{}}}})

    assert ProfileProvider.capture(provider) == {:error, :operation_failed}
  end

  test "run returns a cancelled result without calling a custom provider after stop" do
    provider = open_custom(%{run: {:ok, {:exited, 0}}})
    stop = :atomics.new(1, signed: false)
    :atomics.put(stop, 1, 1)

    opts = %{
      id: "execution-1",
      cwd: ".",
      timeout_ms: 1_000,
      output_limit: 100,
      stop: stop,
      deadline: System.monotonic_time(:millisecond) + 1_000,
      io_buffer: CommandIO.open(100, true)
    }

    assert ProfileProvider.run(provider, ["build"], opts) ==
             {:ok, %{output: "", truncated: false, status: :cancelled, exit_status: nil}}

    refute_received {:run, _}
  end

  describe "a memory provider whose lifetime stops during a call" do
    test "close reports cleanup_unconfirmed" do
      {provider, _} = open_memory()

      assert call_while_lifetime_dies(provider, fn -> ProfileProvider.close(provider) end) ==
               {:error, :cleanup_unconfirmed}
    end

    test "a read reports operation_failed" do
      {provider, _} = open_memory()

      assert call_while_lifetime_dies(provider, fn ->
               ProfileProvider.file(provider, :read, ["/notes.txt"])
             end) == {:error, :operation_failed}
    end

    test "a write reports quiescence_unknown" do
      {provider, _} = open_memory()

      assert call_while_lifetime_dies(provider, fn ->
               ProfileProvider.file(provider, :write, ["/notes.txt", "x"])
             end) == {:error, :quiescence_unknown}
    end

    test "release_failed_open replaces the open error with cleanup_unconfirmed" do
      {provider, _} = open_memory()

      assert call_while_lifetime_dies(provider, fn ->
               ProfileProvider.release_failed_open(provider, {:error, :open_timeout})
             end) == {:error, :cleanup_unconfirmed}
    end
  end

  describe "open of a local checkout with a saved capture" do
    setup do
      {:ok, profile} = Profile.fetch(%{provider: :local, policy: :workspace_write})
      %{profile: profile}
    end

    test "rejects a capture that does not round-trip as invalid_snapshot", %{profile: profile} do
      capture = %Capture{entries: %{"notes.txt" => %{type: :file, content: "x", metadata: %{}}}}

      assert ProfileProvider.open(profile, capture, scope()) == {:error, :invalid_snapshot}
    end

    test "returns the restore error when an entry cannot be written", %{profile: profile} do
      file = %{type: :file, content: "x", metadata: %{mode: :regular}}
      capture = %Capture{entries: %{"notes" => file, "notes/inner.txt" => file}}

      assert ProfileProvider.open(profile, capture, scope()) == {:error, :enotdir}
    end
  end
end
