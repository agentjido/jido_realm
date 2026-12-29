defmodule Jido.Realm.Coverage.SessionBranchesTest do
  use ExUnit.Case, async: true

  alias Jido.Realm.{Placement, Profile, Runner, Session}

  defmodule Provider do
    @moduledoc false
    @behaviour Jido.Realm.Provider

    @impl true
    def open(opts) do
      with {:ok, lease} <- Placement.open(:memory) do
        capabilities = Map.put(lease.capabilities, :snapshots, true)

        {:ok,
         Map.merge(lease, %{
           capabilities: capabilities,
           shared_tree: opts.shared_tree,
           save: opts.save
         })}
      end
    end

    @impl true
    def close(lease, opts) do
      send(opts.test, {:provider_closed, lease.placement})
      Placement.close(lease, [])
    end

    @impl true
    def save(lease, verified_tree), do: lease.save.(verified_tree)
  end

  defmodule Guest do
    @moduledoc false
    @behaviour Jido.Realm.Runner

    @impl true
    def prepare(_runtime, _lease, options), do: {:ok, options}

    @impl true
    def controls(options), do: Map.get(options, :controls, [:bash_command, :checked_source])

    @impl true
    def execute(options, request, _grants), do: options.execute.(request)

    def reconcile(options, _request), do: options.reconcile
  end

  defmodule Adapter do
    @moduledoc false
    @behaviour Jido.Realm.Preview

    @impl true
    def prepare(_lease, options), do: {:ok, options}

    @impl true
    def start(options, request), do: options.start.(request)

    @impl true
    def stop(options, handle) do
      send(options.test, {:preview_stopped, handle})
      options.stop.(handle)
    end

    @impl true
    def running?(handle), do: handle != :stopped

    @impl true
    def verified_source?(_options), do: true
  end

  @target %{host: "127.0.0.1", port: 4173}
  @site %{exec: {:shell, :bash, "serve"}, ports: %{http: 4173}}

  setup do
    {:ok, files} = Profile.resolve(:files)
    %{other_profile: files}
  end

  describe "lifecycle and profile checks" do
    test "open without a configured profile admits the default files profile" do
      session = start_session(profile: nil)

      assert {:ok, %{capabilities: [:files, :tree, :revisions, :search, :streams]}} =
               Session.open(session)
    end

    test "open after close reports the session as closed" do
      session = open_session()
      assert :ok = Session.close(session)
      assert {:error, :session_closed} = Session.open(session)
    end

    test "service, stop_preview and preview_access reject a different profile", ctx do
      session = open_session()

      assert {:error, :realm_profile_mismatch} =
               Session.service(session, ctx.other_profile, {:stop, "id"})

      assert {:error, :realm_profile_mismatch} =
               Session.stop_preview(session, ctx.other_profile, "id")

      assert {:error, :realm_profile_mismatch} =
               Session.preview_access(session, ctx.other_profile, {:unshare, "id"})
    end

    test "preview_access before open reports the session as closed" do
      session = start_session()

      assert {:error, :session_closed} =
               Session.preview_access(session, :configured, {:unshare, "id"})
    end

    test "commands before open reports the session as closed" do
      session = start_session()
      assert {:error, :session_closed} = Session.commands(session, :configured, :all)
    end

    test "run_status for an unknown request returns :not_found" do
      session = open_session()
      assert {:error, :not_found} = Session.run_status(session, :configured, "missing")
    end
  end

  describe "snapshots" do
    test "save before open reports the session as closed" do
      session = start_session()
      assert {:error, :session_closed} = Session.save(session, :configured, nil)
    end

    test "save without a verifying check passes a nil tree to the provider" do
      session = open_session()
      assert {:ok, %{tree: nil}} = Session.save(session, :configured, nil)
    end

    test "save verified by an unknown request returns :unchecked_source" do
      session = open_session()
      assert {:error, :unchecked_source} = Session.save(session, :configured, "missing")
    end

    test "a save whose worker crashes returns :unknown" do
      session = open_session(provider_options: [save: fn _ -> exit(:lost) end])
      assert {:error, :unknown} = Session.save(session, :configured, nil)
    end
  end

  describe "file operations" do
    test "a shared tree rejects a file operation while a run is active" do
      session = open_session(provider_options: [shared_tree: true], runners: gated_runner())
      task = Task.async(fn -> run(session, "busy") end)
      assert_receive {:started, worker, "busy"}

      assert {:error, :busy} = Session.file(session, :configured, :read, "a.txt", nil)

      send(worker, {:respond, fn -> {:ok, Runner.result(:succeeded, 0, "done")} end})
      assert {:ok, %{id: "busy", status: :succeeded}} = Task.await(task)
    end

    test "create_revision is allowed when the host sets no write path pattern" do
      session = open_session()

      assert {:ok, %{operation: :create_revision, path: "notes.txt", revision: revision}} =
               Session.file(session, :configured, :create_revision, "notes.txt", "hello")

      assert is_binary(revision)

      assert {:ok, %{content: "hello"}} =
               Session.file(session, :configured, :read, "notes.txt", nil)
    end
  end

  describe "runs" do
    test "reconcile_run on an open session returns :reconcile_unavailable" do
      session = open_session()
      assert {:error, :reconcile_unavailable} = Session.reconcile_run(session, "any")
    end

    test "reconcile_run returns the runner's cleanup error and keeps the run uncertain" do
      runner =
        runner(%{
          execute: fn _ -> {:error, :unknown} end,
          reconcile: {:error, :cleanup_failed}
        })

      session = open_session(runners: runner)
      assert {:error, {:unknown, "lost"}} = run(session, "lost")
      assert {:error, :cleanup_failed} = Session.reconcile_run(session, "lost")
      assert {:ok, %{status: :unknown}} = Session.run_status(session, :configured, "lost")
      assert {:error, {:unknown, "lost"}} = Session.close(session)
    end

    test "a crashed run worker leaves the request uncertain" do
      session = open_session(runners: runner(%{execute: fn _ -> exit(:boom) end}))
      assert {:error, {:unknown, "crash"}} = run(session, "crash")
      assert {:ok, %{status: :unknown}} = Session.run_status(session, :configured, "crash")
      assert {:error, {:unknown, "crash"}} = Session.close(session)
    end

    test "a coding run on a runner without the Bash control is rejected" do
      session = open_session(runners: runner(%{controls: []}), coding: [bash: true])

      assert {:error, :unsupported_run_options} =
               Session.coding_run(session, :configured, :bash, %{command: "true"}, "bash", :all)
    end

    test "a host command cannot run in the background" do
      session = open_session(commands: commands())

      assert {:error, :background_unavailable} =
               Session.execute(
                 session,
                 :configured,
                 {:command, :ping, %{}},
                 [mode: :background],
                 :all
               )
    end

    test "a host command is rejected while the session is closing" do
      session = open_session(runners: gated_runner(), commands: commands())
      task = Task.async(fn -> run(session, "slow") end)
      assert_receive {:started, worker, "slow"}
      assert {:error, :close_pending} = Session.close(session)

      assert {:error, :session_closed} =
               Session.execute(session, :configured, {:command, :ping, %{}}, [], :all)

      send(worker, {:respond, fn -> {:ok, Runner.result(:succeeded, 0, "done")} end})
      assert {:ok, %{status: :succeeded}} = Task.await(task)
      assert :ok = Session.close(session)
    end

    test "output for an unknown run leaves the session state unchanged" do
      session = open_session()
      before = :sys.get_state(session)
      send(session, {:run_output, "missing", "bytes", false})
      assert :sys.get_state(session) == before
    end

    test "a stray result or monitor message leaves the session state unchanged" do
      session = open_session()
      before = :sys.get_state(session)
      send(session, {:operation_result, make_ref(), {:ok, %{}}})
      send(session, {:DOWN, make_ref(), :process, self(), :normal})
      assert :sys.get_state(session) == before
    end
  end

  describe "execution requests" do
    test "a Bash shell request runs its command when the host allows Bash" do
      session = open_session(runners: echo_runner(), coding: [bash: true])

      assert {:ok, %{id: "sh", status: :succeeded, output: "echo hi"}} =
               Session.execute(
                 session,
                 :configured,
                 {:shell, :bash, "echo hi"},
                 [request_id: "sh"],
                 :all
               )
    end

    test "a Bash shell request is denied when the host does not allow Bash" do
      session = open_session(runners: echo_runner())

      assert {:error, :permission_denied} =
               Session.execute(session, :configured, {:shell, :bash, "echo hi"}, [], :all)
    end

    test "an unknown request shape returns :invalid_run_options" do
      session = open_session()

      assert {:error, :invalid_run_options} =
               Session.execute(session, :configured, {:unknown, :request}, [], :all)
    end

    test "a command before open reports the session as closed" do
      session = start_session(commands: commands())

      assert {:error, :session_closed} =
               Session.execute(session, :configured, {:command, :ping, %{}}, [], :all)
    end

    test "a host command rejects a source reference option" do
      session = open_session(commands: commands())

      assert {:error, :invalid_run_options} =
               Session.execute(
                 session,
                 :configured,
                 {:command, :ping, %{}},
                 [source_ref: "abc"],
                 :all
               )
    end

    test "a Bash check command runs with its source reference" do
      session =
        open_session(runners: echo_runner(), commands: command({:check, :bash, "make test"}))

      assert {:ok, %{status: :succeeded, check: :verify, check_id: "c1", source_ref: "abc"}} =
               Session.execute(
                 session,
                 :configured,
                 {:command, :verify, %{}},
                 [request_id: "c1", source_ref: "abc"],
                 :all
               )
    end

    test "a Bash check command rejects options that are not a map" do
      commands = command({:check, :bash, "make test"}, timeout_ms: 1)
      session = open_session(runners: echo_runner(), commands: commands)

      assert {:error, :invalid_run_options} =
               Session.execute(session, :configured, {:command, :verify, %{}}, [], :all)
    end

    test "a Bash check command returns the request error for its options" do
      commands = command({:check, :bash, "make test"}, %{cwd: "../out"})
      session = open_session(runners: echo_runner(), commands: commands)

      assert {:error, :invalid_path} =
               Session.execute(session, :configured, {:command, :verify, %{}}, [], :all)
    end

    test "an entry point check command runs on the selected runtime" do
      session =
        open_session(
          runners: %{python: {Guest, %{execute: echo()}}},
          commands: command({:check, :python, "check.py"})
        )

      assert {:ok, %{status: :succeeded, check: :verify, check_id: "c2", runtime: :python}} =
               Session.execute(
                 session,
                 :configured,
                 {:command, :verify, %{}},
                 [request_id: "c2"],
                 :all
               )
    end

    test "a shell command runs its registered script" do
      session = open_session(runners: echo_runner(), commands: command({:shell, :bash, "make"}))

      assert {:ok, %{status: :succeeded, output: "make"}} =
               Session.execute(session, :configured, {:command, :verify, %{}}, [], :all)
    end

    test "a repeated background request replays its ID without running again" do
      test = self()

      execute = fn request ->
        send(test, {:started, self(), request.id})
        receive do: (:finish -> {:ok, Runner.result(:succeeded, 0)})
      end

      session =
        open_session(runners: runner(%{execute: execute, controls: [:bounded_progress]}))

      spec = {:entrypoint, :bash, "run.sh"}
      opts = [mode: :background, request_id: "bg"]
      assert {:ok, %{id: "bg"}} = Session.execute(session, :configured, spec, opts, :all)
      assert_receive {:started, worker, "bg"}
      links = Process.info(session, :links)
      assert {:ok, %{id: "bg"}} = Session.execute(session, :configured, spec, opts, :all)
      # A second run would link its worker to the session before the reply.
      assert Process.info(session, :links) == links
      send(worker, :finish)
    end

    test "commands drops an invalid command definition" do
      commands = Map.put(commands(), :broken, %{grant: :broken})
      session = open_session(commands: commands)
      assert {:ok, [%{name: :ping}]} = Session.commands(session, :configured, :all)
    end

    test "commands that are not a map leave the commands capability unavailable" do
      session = open_session(commands: :none)
      assert {:error, :commands_unavailable} = Session.commands(session, :configured, :all)
    end
  end

  describe "shutdown" do
    test "shutdown waits for a run that finishes and then releases the placement" do
      session = open_session(runners: gated_runner())
      task = Task.async(fn -> run(session, "late") end)
      assert_receive {:started, worker, "late"}
      finish = fn -> {:ok, Runner.result(:succeeded, 0, "late")} end
      assert :ok = stop_while_running(session, worker, finish)
      assert {:ok, %{id: "late", status: :succeeded, output: "late"}} = Task.await(task)
      assert_received {:provider_closed, _}
    end

    test "shutdown keeps the placement when an active run crashes" do
      session = open_session(runners: gated_runner())
      task = Task.async(fn -> run(session, "doomed") end)
      assert_receive {:started, worker, "doomed"}
      assert :ok = stop_while_running(session, worker, fn -> exit(:boom) end)
      assert {:error, {:unknown, "doomed"}} = Task.await(task)
      refute_received {:provider_closed, _}
    end

    # Releases the gated run only after the stop request reaches the session,
    # so shutdown starts while the run is still active.
    defp stop_while_running(session, worker, reply) do
      :erlang.trace(session, true, [:receive])
      stopper = Task.async(fn -> GenServer.stop(session) end)
      assert_receive {:trace, ^session, :receive, {:system, _, {:terminate, _}}}
      send(worker, {:respond, reply})
      Task.await(stopper)
    end
  end

  describe "checked previews" do
    test "start_checked_preview before open reports the session as closed" do
      session = start_session(preview_options(ok_start()))

      assert {:error, :session_closed} =
               Session.start_checked_preview(session, :configured, :site, "ref")
    end

    test "start_checked_preview without a source reference returns :unchecked_source" do
      session = open_session(preview_options(ok_start()))

      assert {:error, :unchecked_source} =
               Session.start_checked_preview(session, :configured, :site, nil)
    end

    test "start_checked_preview for an unregistered service returns :unknown_service" do
      session =
        open_session(
          preview_options(ok_start()) ++
            [runners: runner(%{execute: check(:succeeded)}), coding: [checks: lint()]]
        )

      assert {:ok, %{status: :succeeded, source_ref: "abc"}} = lint_run(session, "check")

      assert {:error, :unknown_service} =
               Session.start_checked_preview(session, :configured, :missing, "abc")
    end
  end

  describe "previews" do
    test "a second preview is rejected while the first one is starting" do
      test = self()

      start = fn request ->
        send(test, {:preview_starting, self(), request.id})
        receive do: (:ready -> {:ok, :handle, @target})
      end

      session = open_session(preview_options(start))
      task = Task.async(fn -> start_preview(session) end)
      assert_receive {:preview_starting, worker, id}

      assert {:error, :preview_in_progress} = start_preview(session)

      send(worker, :ready)
      assert {:ok, %{id: ^id, url: "http://gateway.test/preview/" <> _}} = Task.await(task)
    end

    test "stop_preview for an unknown preview returns :not_found" do
      session = open_session(preview_options(ok_start()))
      assert {:error, :not_found} = Session.stop_preview(session, :configured, "missing")
    end

    test "sharing a preview whose process stopped returns :not_found" do
      session = open_session(preview_options(fn _ -> {:ok, :stopped, @target} end))
      assert {:ok, %{id: id}} = start_preview(session)

      assert {:error, :not_found} =
               Session.preview_access(session, :configured, {:share, id, 1_000})
    end

    test "sharing an unknown preview returns :not_found" do
      session = open_session(preview_options(ok_start()))
      assert {:ok, %{id: _}} = start_preview(session)

      assert {:error, :not_found} =
               Session.preview_access(session, :configured, {:share, "missing", 1_000})
    end

    test "a preview that fails with a handle closes the session and stops on release" do
      session = open_session(preview_options(fn _ -> {:error, :not_ready, :failed_handle} end))
      assert {:error, :not_ready} = start_preview(session)
      assert {:error, :session_closed} = Session.open(session)
      assert :ok = Session.close(session)
      assert_received {:preview_stopped, :failed_handle}
      assert_received {:provider_closed, _}
    end

    test "a crashed preview worker leaves the session uncertain" do
      test = self()

      start = fn request ->
        send(test, {:preview_request, request.id})
        exit(:boom)
      end

      session = open_session(preview_options(start))
      assert {:error, {:unknown, id}} = start_preview(session)
      assert_received {:preview_request, ^id}
      assert {:error, {:unknown, ^id}} = Session.close(session)
    end

    test "a failed preview stop keeps an uncertain run unresolved" do
      opts =
        preview_options(ok_start(), fn _ -> {:error, :stop_failed} end) ++
          [runners: runner(%{execute: fn _ -> {:error, :unknown} end})]

      session = open_session(opts)
      assert {:ok, %{id: preview}} = start_preview(session)
      assert {:error, {:unknown, "lost"}} = run(session, "lost")
      assert {:error, :stop_failed} = Session.stop_preview(session, :configured, preview)
      assert {:error, {:unknown, "lost"}} = Session.close(session)
    end
  end

  describe "services" do
    test "starting a service before open reports the session as closed" do
      session = start_session(service_options(ok_start()))

      assert {:error, :session_closed} =
               Session.service(session, :configured, {:start, :site, []})
    end

    test "exposing a port before open reports the session as closed" do
      session = start_session(service_options(ok_start()))

      assert {:error, :session_closed} =
               Session.service(session, :configured, {:expose, "id", :http, [access: :private]})
    end

    test "a second service start returns :service_in_progress" do
      session = open_session(service_options(ok_start()))
      assert {:ok, %{id: _, ports: [:http]}} = start_service(session)
      assert {:error, :service_in_progress} = start_service(session)
    end

    test "stopping an unknown service returns :not_found" do
      session = open_session(service_options(ok_start()))
      assert {:error, :not_found} = Session.service(session, :configured, {:stop, "missing"})
    end

    test "closing a public port needs the publication grant and only works once" do
      session = open_session(service_options(ok_start()))
      assert {:ok, %{id: service}} = start_service(session)

      assert {:ok, %{id: endpoint, url: "https://public.test/share/" <> _}} =
               Session.service(
                 session,
                 :configured,
                 {:expose, service, :http, [access: :public, ttl_ms: 1_000]}
               )

      assert {:error, :permission_denied} =
               Session.service(session, :configured, {:close_port, endpoint, [:expose]})

      assert :ok = Session.service(session, :configured, {:close_port, endpoint, :all})

      assert {:error, :not_found} =
               Session.service(session, :configured, {:close_port, endpoint, :all})
    end

    test "a service that requires a check rejects an unknown verifying request" do
      session = open_session(service_options(ok_start(), require_check: :lint))

      assert {:error, :unchecked_source} =
               start_service(session, verified_by: "missing")
    end

    test "a service that requires a check rejects a failed check" do
      opts =
        service_options(ok_start(), require_check: :lint) ++
          [runners: runner(%{execute: check(:failed)}), coding: [checks: lint()]]

      session = open_session(opts)
      assert {:ok, %{status: :failed}} = lint_run(session, "failed-check")

      assert {:error, :unchecked_source} =
               start_service(session, verified_by: "failed-check")
    end

    test "a service that fails with a handle closes the session and stops on release" do
      session = open_session(service_options(fn _ -> {:error, :not_ready, :service_handle} end))
      assert {:error, :not_ready} = start_service(session)
      assert {:error, :session_closed} = Session.open(session)
      assert :ok = Session.close(session)
      assert_received {:preview_stopped, :service_handle}
    end

    test "a crashed service worker leaves the session uncertain" do
      test = self()

      start = fn request ->
        send(test, {:service_request, request.id})
        exit(:boom)
      end

      session = open_session(service_options(start))
      assert {:error, {:unknown, id}} = start_service(session)
      assert_received {:service_request, ^id}
      assert {:error, {:unknown, ^id}} = Session.close(session)
    end
  end

  defp start_session(opts \\ []) do
    {provider_options, opts} = Keyword.pop(opts, :provider_options, [])
    {:ok, profile} = Profile.resolve(:program)

    provider =
      Map.merge(
        %{test: self(), shared_tree: false, save: fn tree -> {:ok, %{tree: tree}} end},
        Map.new(provider_options)
      )

    defaults = [owner: self(), profile: profile, provider: {Provider, provider}]
    start_supervised!({Session, Keyword.merge(defaults, opts)}, id: make_ref())
  end

  defp open_session(opts \\ []) do
    session = start_session(opts)
    assert {:ok, _} = Session.open(session)
    session
  end

  defp runner(options), do: %{bash: {Guest, options}}

  defp gated_runner do
    test = self()

    runner(%{
      execute: fn request ->
        send(test, {:started, self(), request.id})
        receive do: ({:respond, reply} -> reply.())
      end
    })
  end

  defp check(status) do
    fn request -> {:ok, Map.put(Runner.result(status, 0), :source_ref, request.source_ref)} end
  end

  defp lint, do: %{lint: %{command: "make lint"}}

  defp lint_run(session, id) do
    Session.coding_run(session, :configured, :check, %{name: :lint, source_ref: "abc"}, id, :all)
  end

  defp commands do
    %{ping: %{schema: Jido.Joi.object(%{}), grant: :ping, read: [], run: fn _, _ -> :pong end}}
  end

  defp command(exec, options \\ nil) do
    command = %{schema: Jido.Joi.object(%{}), grant: :verify, exec: exec}
    %{verify: if(options, do: Map.put(command, :options, options), else: command)}
  end

  defp echo do
    fn request ->
      result = Runner.result(:succeeded, 0, Map.get(request, :command, ""))
      {:ok, Map.put(result, :source_ref, request[:source_ref])}
    end
  end

  defp echo_runner, do: runner(%{execute: echo()})

  defp run(session, id) do
    Session.execute(session, :configured, {:entrypoint, :bash, "run.sh"}, [request_id: id], :all)
  end

  defp ok_start, do: fn _ -> {:ok, :handle, @target} end

  defp preview_options(start, stop \\ fn _ -> :ok end) do
    [
      preview: {Adapter, %{test: self(), start: start, stop: stop}},
      preview_base_url: "http://gateway.test/preview",
      preview_viewers: [:reviewer],
      preview_public_base_url: "https://public.test/share",
      preview_max_public_ms: 60_000
    ]
  end

  defp service_options(start, service \\ []) do
    services = %{site: Map.merge(@site, Map.new(service))}
    preview_options(start) ++ [services: services]
  end

  defp start_preview(session) do
    {:ok, request} = Runner.preview_request(:bash, "serve.sh", [])
    Session.start_preview(session, :configured, request)
  end

  defp start_service(session, opts \\ []),
    do: Session.service(session, :configured, {:start, :site, opts})
end
