defmodule Jido.Realm.Coverage.SandboxBranchesTest do
  use ExUnit.Case, async: true

  alias Jido.Realm.Host.Sandbox
  alias Jido.Realm.Host.Sandbox.Backends.Local
  alias Jido.Realm.Host.Sandbox.Server

  @moduletag :tmp_dir

  defmodule ScriptedBackend do
    @moduledoc false
    # A controller backend whose failures are selected by the test.
    # `.fail-stop` in the root makes stop_service return the error named in the file.
    # `.fail-destroy` in the root makes destroy fail.
    @behaviour Jido.Realm.Host.Sandbox.Backend

    @impl true
    def open(sandbox, opts) do
      case Keyword.get(opts, :open, :ok) do
        :ok ->
          capabilities = %{
            provider: Keyword.fetch!(opts, :provider),
            exec: true,
            beam_call: true,
            stdin: :closed
          }

          {:ok, %{root: sandbox.root, test: Keyword.fetch!(opts, :test)}, capabilities}

        :undeletable_root ->
          held = Path.join(sandbox.root, "held")
          File.mkdir!(held)
          File.write!(Path.join(held, "file"), "")
          File.chmod!(held, 0o500)
          {:error, :open_failed}
      end
    end

    @impl true
    def start_service(state, spec) do
      executable = Map.get(spec, :executable)

      # Suspend the controller right after this start replies, before it can
      # handle any later request. The test resumes it with :sys.resume/1.
      if executable == "suspend",
        do: send(self(), {:system, {state.test, :suspended}, :suspend})

      handle =
        if executable == "port",
          do: Port.open({:spawn_executable, "/bin/cat"}, [:binary]),
          else: make_ref()

      send(state.test, {:started, executable, handle})

      {:ok,
       %{
         kind: spec.kind,
         executable: executable,
         handle: handle,
         status: :running,
         output: "",
         truncated: false,
         output_limit: 0,
         exit_status: nil
       }}
    end

    @impl true
    def finish_service(_, %{executable: "start_fails"}, _), do: {:error, {:start_failed, :boom}}

    def finish_service(_, service, code),
      do: {:ok, %{service | status: :exited, exit_status: code}}

    @impl true
    def stop_service(state, service) do
      case File.read(Path.join(state.root, ".fail-stop")) do
        {:ok, reason} ->
          {:error, String.to_existing_atom(reason)}

        _ ->
          if is_port(service.handle) and Port.info(service.handle) != nil,
            do: Port.close(service.handle)

          :ok
      end
    end

    @impl true
    def destroy(state) do
      if File.exists?(Path.join(state.root, ".fail-destroy")),
        do: {:error, :destroy_failed},
        else: :ok
    end
  end

  defp start_scripted(tmp_dir, opts) do
    id = Base.encode16(:crypto.strong_rand_bytes(12), case: :lower)
    root = Path.join(tmp_dir, id)
    owner = Keyword.get(opts, :owner)

    backend_opts =
      opts
      |> Keyword.take([:open, :provider])
      |> Keyword.put_new(:provider, :scripted)
      |> Keyword.put(:test, self())

    args = {id, {:owned, root}, :full_access, ScriptedBackend, backend_opts, owner}

    {:ok, pid} =
      DynamicSupervisor.start_child(Jido.Realm.Host.Sandbox.Supervisor, {Server, args})

    {pid, id, root}
  end

  defp scripted_sandbox(tmp_dir, opts \\ []) do
    {_pid, id, root} = start_scripted(tmp_dir, opts)
    {:ok, sandbox} = Sandbox.attach(id)

    on_exit(fn ->
      File.rm(Path.join(root, ".fail-stop"))
      File.rm(Path.join(root, ".fail-destroy"))
      Sandbox.destroy(sandbox)
    end)

    sandbox
  end

  defp local_sandbox(opts \\ []) do
    {:ok, sandbox} = Sandbox.open(opts)
    on_exit(fn -> Sandbox.destroy(sandbox) end)
    sandbox
  end

  defp await_down(pid) do
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _}, 5_000
  end

  # Receive tracing reports each message as it reaches the controller's
  # mailbox, so a test can wait for the controller's own events.
  defp trace_controller(pid), do: :erlang.trace(pid, true, [:receive])

  # Waits until the controller has handled a message that has already arrived.
  defp await_handled(pid), do: _ = :sys.get_state(pid)

  describe "Sandbox API" do
    test "open refuses an owner that is not a pid" do
      assert {:error, :invalid_input} = Sandbox.open(owner: :not_a_pid)
    end

    test "delete refuses the sandbox root and keeps it" do
      sandbox = local_sandbox()

      assert {:error, :invalid_input} = Sandbox.delete(sandbox, ".")
      assert File.dir?(sandbox.root)
    end

    test "verify_files with default arguments accepts matching content" do
      sandbox = local_sandbox()
      :ok = Sandbox.write(sandbox, "a.txt", "a")

      assert :ok = Sandbox.verify_files(sandbox, ".", %{"a.txt" => %{bytes: "a", mode: 0o644}})

      assert {:error, :content_mismatch} =
               Sandbox.verify_files(sandbox, ".", %{"a.txt" => %{bytes: "b", mode: 0o644}})
    end

    test "a BEAM service receives its environment and a raising call returns target_call" do
      sandbox = local_sandbox()
      {:ok, id} = Sandbox.start_service(sandbox, %{kind: :beam, env: [{"COVERAGE_ENV", "1"}]})

      assert {:ok, ~c"1"} = Sandbox.call(sandbox, id, :os, :getenv, [~c"COVERAGE_ENV"])

      assert {:error, {:target_call, :error, :boom}} =
               Sandbox.call(sandbox, id, :erlang, :error, [:boom])
    end

    test "the erlexec runner starts a BEAM service through the local start path" do
      sandbox = local_sandbox(runner: :erlexec)
      assert %{cancellation: :process_group} = Sandbox.capabilities(sandbox)

      {:ok, id} = Sandbox.start_service(sandbox, %{kind: :beam, env: [{"COVERAGE_ENV", "2"}]})

      assert {:ok, %{kind: :beam, status: :running}} = Sandbox.service_status(sandbox, id)
      assert {:ok, ~c"2"} = Sandbox.call(sandbox, id, :os, :getenv, [~c"COVERAGE_ENV"])
    end

    test "a BEAM service whose environment the port refuses returns the peer start error" do
      sandbox = local_sandbox()

      assert {:error, {:badarg, [{:erlang, :open_port, _, _} | _]}} =
               Sandbox.start_service(sandbox, %{kind: :beam, env: [{"A=B", "1"}]})

      assert {:ok, %{services: services}} = Sandbox.info(sandbox)
      assert services == %{}
    end

    test "an exec whose environment the port refuses reports exec_start" do
      sandbox = local_sandbox()

      assert {:error, {:exec_start, message}} =
               Sandbox.exec(sandbox, "true", [], env: [{"A=B", "1"}])

      assert message =~ "invalid option"
    end
  end

  describe "Local backend" do
    test "start_service refuses a service kind it does not know" do
      sandbox = %Sandbox{id: "local", pid: self(), root: System.tmp_dir!()}
      assert {:error, :unsupported_service} = Local.start_service(sandbox, %{kind: :other})
    end

    test "start_service refuses a working directory outside the root", %{tmp_dir: tmp_dir} do
      sandbox = %Sandbox{id: "local", pid: self(), root: tmp_dir}

      assert {:error, :invalid_path} =
               Local.start_service(sandbox, %{kind: :exec, executable: "true", dir: "../out"})
    end

    test "stopping a BEAM service whose peer already exited succeeds" do
      sandbox = %Sandbox{id: "local", pid: self(), root: System.tmp_dir!()}
      peer = spawn(fn -> :ok end)
      await_down(peer)

      assert :ok = Local.stop_service(sandbox, %{kind: :beam, status: :running, handle: peer})
    end
  end

  describe "controller requests" do
    test "a checkout sandbox refuses deployment claims", %{tmp_dir: tmp_dir} do
      checkout = Path.join(tmp_dir, "checkout")
      File.mkdir_p!(checkout)
      sandbox = local_sandbox(provider: :local, checkout: checkout)

      assert {:error, {:unsupported_capability, :checkout_deployment}} =
               Sandbox.claim_deployment(sandbox, :target)
    end

    test "a deployment call to a missing BEAM service reports it unavailable" do
      {:ok, sandbox} = Sandbox.claim_deployment(local_sandbox(), :target)

      assert {:error, :beam_service_unavailable} =
               Sandbox.call(sandbox, "missing", :erlang, :node, [])
    end

    test "an unknown file operation is refused" do
      sandbox = local_sandbox()

      assert {:error, :unsupported_file_operation} =
               GenServer.call(sandbox.pid, {:files, :chmod, ["a.txt"]})
    end

    test "an upload chunk without a started upload reports busy" do
      sandbox = local_sandbox()
      assert {:error, :busy} = Sandbox.upload(sandbox, {:chunk, "data"})
    end

    test "the status of an unknown service is not found" do
      assert {:error, :service_not_found} = Sandbox.service_status(local_sandbox(), "missing")
    end

    test "stopping an unknown service is not found" do
      assert {:error, :service_not_found} = Sandbox.stop_service(local_sandbox(), "missing")
    end

    test "a read-only policy refuses BEAM calls" do
      sandbox = local_sandbox(policy: :read_only)

      assert {:error, {:policy_denied, :execute}} =
               Sandbox.call(sandbox, "any", :erlang, :node, [])
    end

    test "a read-only policy refuses service stop" do
      sandbox = local_sandbox(policy: :read_only)
      assert {:error, {:policy_denied, :execute}} = Sandbox.stop_service(sandbox, "any")
    end

    test "a stdin pipe without an input buffer is unsupported" do
      sandbox = local_sandbox()

      assert {:error, {:unsupported_capability, :stdin}} =
               Sandbox.start_service(sandbox, %{kind: :exec, executable: "cat", stdin: :pipe})
    end

    test "a service spec that is not a map is invalid" do
      assert {:error, :invalid_service} = Sandbox.start_service(local_sandbox(), :not_a_spec)
    end

    test "aborting an upload after the checkout changed reports quiescence_unknown",
         %{tmp_dir: tmp_dir} do
      checkout = Path.join(tmp_dir, "checkout")
      moved = checkout <> "-moved"
      File.mkdir_p!(checkout)
      {:ok, sandbox} = Sandbox.open(provider: :local, checkout: checkout)

      assert :ok = Sandbox.upload(sandbox, {:begin, "a.txt"})
      File.rename!(checkout, moved)
      File.mkdir!(checkout)

      assert {:error, :quiescence_unknown} = Sandbox.upload(sandbox, :abort)

      File.rmdir!(checkout)
      File.rename!(moved, checkout)
      assert :ok = Sandbox.upload(sandbox, :abort)
      assert {:ok, []} = File.ls(checkout)
      assert :ok = Sandbox.destroy(sandbox)
    end
  end

  describe "local files" do
    setup do
      %{sandbox: local_sandbox()}
    end

    test "a path through a regular file reports enotdir", %{sandbox: sandbox} do
      :ok = Sandbox.write(sandbox, "file.txt", "x")
      assert {:error, :enotdir} = Sandbox.read(sandbox, "file.txt/child")
    end

    test "a path under an unlistable directory keeps its spelling", %{sandbox: sandbox} do
      :ok = Sandbox.write(sandbox, "locked/inner", "x")
      locked = Path.join(sandbox.root, "locked")
      File.chmod!(locked, 0o311)
      on_exit(fn -> File.chmod(locked, 0o700) end)

      assert {:ok, path} = Sandbox.path(sandbox, "locked/inner")
      assert path == Path.join(locked, "inner")
    end

    test "a bounded read of an empty file returns empty bytes", %{sandbox: sandbox} do
      :ok = Sandbox.write(sandbox, "empty", "")
      assert {:ok, ""} = Sandbox.read(sandbox, "empty", 10)
    end

    test "a bounded read of an unreadable file reports eacces", %{sandbox: sandbox} do
      :ok = Sandbox.write(sandbox, "secret", "hidden")
      File.chmod!(Path.join(sandbox.root, "secret"), 0o000)
      assert {:error, :eacces} = Sandbox.read(sandbox, "secret", 10)
    end

    test "a bounded read of a missing file reports enoent", %{sandbox: sandbox} do
      assert {:error, :enoent} = Sandbox.read(sandbox, "missing", 10)
    end

    test "a ranged read of an unreadable file reports eacces", %{sandbox: sandbox} do
      :ok = Sandbox.write(sandbox, "secret", "hidden")
      File.chmod!(Path.join(sandbox.root, "secret"), 0o000)
      assert {:error, :eacces} = Sandbox.read(sandbox, "secret", 0, 4)
    end

    test "moving a FIFO is unsupported and leaves it in place", %{sandbox: sandbox} do
      {_, 0} = System.cmd("mkfifo", [Path.join(sandbox.root, "pipe")])

      assert {:error, {:unsupported_capability, :move_entry_type}} =
               Sandbox.move(sandbox, "pipe", "moved")

      assert {:ok, %{type: :other}} = File.lstat(Path.join(sandbox.root, "pipe"))
      refute File.exists?(Path.join(sandbox.root, "moved"))
    end

    test "a file view over a FIFO reports the unsupported entry", %{sandbox: sandbox} do
      :ok = Sandbox.write(sandbox, "a.txt", "a")
      {_, 0} = System.cmd("mkfifo", [Path.join(sandbox.root, "pipe")])

      assert {:error, {:unsupported_file, "pipe"}} = Sandbox.file_view(sandbox)
    end

    test "a file view over a listable but unsearchable directory reports eacces",
         %{sandbox: sandbox} do
      :ok = Sandbox.write(sandbox, "noexec/file.txt", "x")
      noexec = Path.join(sandbox.root, "noexec")
      File.chmod!(noexec, 0o644)
      on_exit(fn -> File.chmod(noexec, 0o755) end)

      assert {:error, :eacces} = Sandbox.file_view(sandbox)
    end
  end

  describe "scripted backend" do
    test "a failed open whose root cannot be removed retries and stops once removal succeeds",
         %{tmp_dir: tmp_dir} do
      {pid, id, root} = start_scripted(tmp_dir, open: :undeletable_root)
      held = Path.join(root, "held")
      on_exit(fn -> File.chmod(held, 0o700) end)

      assert {:error, :cleanup_unconfirmed} = GenServer.call(pid, :handle)
      assert {:error, :not_found} = Sandbox.attach(id)

      send(pid, :release_failed_root)
      assert {:error, :cleanup_unconfirmed} = GenServer.call(pid, :handle)
      assert File.exists?(Path.join(held, "file"))

      File.chmod!(held, 0o700)
      send(pid, :release_failed_root)
      await_down(pid)
      refute File.exists?(root)
    end

    test "a failed open removes its root when the supervisor stops it", %{tmp_dir: tmp_dir} do
      {pid, _id, root} = start_scripted(tmp_dir, open: :undeletable_root)
      held = Path.join(root, "held")
      on_exit(fn -> File.chmod(held, 0o700) end)

      assert {:error, :cleanup_unconfirmed} = GenServer.call(pid, :handle)
      File.chmod!(held, 0o700)

      assert :ok = DynamicSupervisor.terminate_child(Jido.Realm.Host.Sandbox.Supervisor, pid)
      refute File.exists?(root)
    end

    test "an abnormal port exit of a running Apple service fences further work",
         %{tmp_dir: tmp_dir} do
      sandbox = scripted_sandbox(tmp_dir, provider: :apple_container)
      {:ok, id} = Sandbox.start_service(sandbox, %{kind: :exec, executable: "port"})
      assert_receive {:started, "port", port}

      send(sandbox.pid, {:EXIT, port, :killed})

      assert {:ok, %{status: :running, cleanup_error: {:error, :quiescence_unknown}}} =
               Sandbox.service_status(sandbox, id)

      assert {:error, :quiescence_unknown} = Sandbox.write(sandbox, "a.txt", "a")
    end

    test "an abnormal port exit of a finished Apple service leaves work unfenced",
         %{tmp_dir: tmp_dir} do
      sandbox = scripted_sandbox(tmp_dir, provider: :apple_container)
      {:ok, id} = Sandbox.start_service(sandbox, %{kind: :exec, executable: "port"})
      assert_receive {:started, "port", port}

      send(sandbox.pid, {port, {:exit_status, 0}})
      send(sandbox.pid, {:EXIT, port, :killed})

      assert {:ok, service} = Sandbox.service_status(sandbox, id)
      assert %{status: :exited, exit_status: 0} = service
      refute Map.has_key?(service, :cleanup_error)
      assert :ok = Sandbox.write(sandbox, "a.txt", "a")
    end

    test "an exit signal from a non-port service handle marks the service exited",
         %{tmp_dir: tmp_dir} do
      sandbox = scripted_sandbox(tmp_dir)
      {:ok, id} = Sandbox.start_service(sandbox, %{kind: :exec, executable: "ref"})
      assert_receive {:started, "ref", handle}

      send(sandbox.pid, {:EXIT, handle, :boom})

      assert {:ok, %{status: :exited, exit_status: :boom}} = Sandbox.service_status(sandbox, id)
    end

    test "a timeout whose stop fails records the cleanup error", %{tmp_dir: tmp_dir} do
      sandbox = scripted_sandbox(tmp_dir)
      File.write!(Path.join(sandbox.root, ".fail-stop"), "cleanup_unconfirmed")

      trace_controller(sandbox.pid)

      {:ok, id} =
        Sandbox.start_service(sandbox, %{kind: :exec, executable: "ref", timeout: 20})

      assert_receive {:trace, _, :receive, {:timeout, ^id}}
      await_handled(sandbox.pid)

      assert {:ok, %{status: :running, cleanup_error: {:error, :cleanup_unconfirmed}}} =
               Sandbox.service_status(sandbox, id)

      assert {:ok, %{sandbox: %Sandbox{}}} = Sandbox.info(sandbox)
      assert :ok = Sandbox.write(sandbox, "a.txt", "a")
    end

    test "a stop with unknown quiescence returns it and records the cleanup error",
         %{tmp_dir: tmp_dir} do
      sandbox = scripted_sandbox(tmp_dir)
      {:ok, id} = Sandbox.start_service(sandbox, %{kind: :exec, executable: "ref"})
      File.write!(Path.join(sandbox.root, ".fail-stop"), "quiescence_unknown")

      assert {:error, :quiescence_unknown} = Sandbox.stop_service(sandbox, id)

      assert {:ok, %{status: :running, cleanup_error: {:error, :quiescence_unknown}}} =
               Sandbox.service_status(sandbox, id)
    end

    test "a start failure reported at exit appears without its wrapper", %{tmp_dir: tmp_dir} do
      sandbox = scripted_sandbox(tmp_dir)
      {:ok, id} = Sandbox.start_service(sandbox, %{kind: :exec, executable: "start_fails"})
      assert_receive {:started, "start_fails", handle}

      send(sandbox.pid, {handle, {:exit_status, 1}})

      assert {:ok, %{services: %{^id => %{status: :failed, error: :boom}}}} =
               Sandbox.info(sandbox)

      assert {:error, :boom} = Sandbox.service_status(sandbox, id)
    end

    test "an owner exit with a failed release unregisters and retries on request",
         %{tmp_dir: tmp_dir} do
      owner = spawn(fn -> receive do: (:never -> :ok) end)
      {pid, id, root} = start_scripted(tmp_dir, owner: owner)
      {:ok, sandbox} = Sandbox.attach(id)
      File.write!(Path.join(root, ".fail-destroy"), "")
      trace_controller(pid)

      Process.exit(owner, :kill)
      assert_receive {:trace, ^pid, :receive, {:DOWN, _, :process, ^owner, :killed}}
      await_handled(pid)
      assert {:error, :not_found} = Sandbox.attach(id)

      assert {:ok, %{sandbox: %Sandbox{id: ^id}}} = Sandbox.info(sandbox)
      assert File.exists?(root)

      File.rm!(Path.join(root, ".fail-destroy"))
      send(pid, :release_owner_resources)
      await_down(pid)
      refute File.exists?(root)
    end
  end

  describe "exec deadline" do
    # The controller stays suspended from its start reply until the client's
    # first status request is queued. The controller's own timeout is queued
    # after that request, so the client sees a running service past its
    # deadline and the controller times the service out before the client's stop.
    defp exec_past_deadline(sandbox, control) do
      pid = sandbox.pid
      trace_controller(pid)
      control = Map.put(control, :wait_ms, 0)

      exec =
        Task.async(fn -> Sandbox.exec(sandbox, "suspend", [], [timeout: 60_000], control) end)

      assert_receive {:suspended, :ok}
      assert_receive {:trace, ^pid, :receive, {:"$gen_call", _, {:service_status, id}}}
      send(pid, {:timeout, id})
      :ok = :sys.resume(pid)
      Task.await(exec)
    end

    test "without a stop flag, exec stops the service and returns timeout",
         %{tmp_dir: tmp_dir} do
      sandbox = scripted_sandbox(tmp_dir)
      assert {:error, :timeout} = exec_past_deadline(sandbox, %{})
    end

    test "with an unset stop flag, exec returns the controller's timed-out record",
         %{tmp_dir: tmp_dir} do
      sandbox = scripted_sandbox(tmp_dir)
      stop = :atomics.new(1, [])

      assert {:ok, %{status: :timed_out, exit_status: 124}} =
               exec_past_deadline(sandbox, %{stop: stop})
    end
  end
end
