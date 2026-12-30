defmodule Jido.Shell.Backend.Bash do
  @moduledoc """
  Backend that executes real Bash scripts via the `:bash` library
  ([tv-labs/bash](https://github.com/tv-labs/bash)).

  Unlike `Jido.Shell.Backend.Local`, which parses commands with the Jido shell
  parser and routes each statement to a registered command module, this backend
  hands the entire command line to a persistent `Bash.Session` GenServer. That
  means loops, conditionals, variable assignments, arithmetic expansion, and
  pipes all work as in normal Bash — state (variables, functions, cwd)
  persists across calls within the same jido session.

  The Local backend's `bash` command runs scripts in the same interpreter with
  the same sandbox, starting a fresh `Bash.Session` for each call.

  Registered Jido commands (`echo`, `ls`, `cat`, …) are bridged into bash via
  `Jido.Shell.Backend.Bash.JidoInterop`, with bash function shims installed at
  init time so scripts can call them by their familiar names. Filesystem I/O
  routes through `Jido.Shell.Backend.Bash.VfsAdapter`, which delegates to
  `Jido.Shell.VFS`. The backend pins `command_policy: :no_external`, so bash
  scripts cannot spawn any host process — every effective command is either a
  bash builtin or a Jido interop call.

  ## Isolation model

  Four layers enforce sandbox boundaries:

    1. **Command policy** — `command_policy: [commands: :no_external]` prevents
       any OS process from being spawned. Only bash builtins, user-defined shell
       functions, and Jido interop calls may execute.

    2. **Virtual filesystem** — all file I/O (redirections, `source`, PATH
       resolution, glob expansion, test operators) routes through
       `Jido.Shell.Backend.Bash.VfsAdapter`, which delegates to
       `Jido.Shell.VFS`. No `File.*` or `:file.*` calls reach the host.

    3. **Sanitised environment** — `HOME`, `PATH`, and `MACHTYPE` are overridden
       with sandbox-safe values so the `:bash` library's init does not leak
       host-system information into session variables. User-supplied env values
       from `config.env` take precedence via merge ordering.

    4. **Interop trust boundary** — `defbash` handlers in
       `Jido.Shell.Backend.Bash.JidoInterop` execute as **unrestricted Elixir
       code** inside the same BEAM process as the session. The `:bash` library
       provides no sandbox around interop function bodies. Any module loaded via
       the `apis:` option has full access to `System.*`, `File.*`, `Port.*`,
       `spawn`, and the rest of the BEAM. **Only load interop modules you have
       audited.** The built-in `JidoInterop` is safe — it delegates every call
       to `Jido.Shell.CommandRunner`, which routes through VFS and the command
       registry.

  ## Known limitations

    * External binaries (`grep`, `sed`, `awk`, `find`, `curl`, …) are blocked by
      the command policy — use the bridged Jido commands instead.
    * Glob support (`VfsAdapter.wildcard/3`) covers simple `*`/`?` patterns
      only.
    * No command can reach the network: external binaries are blocked. Network
      commands such as `curl` are checked against the command's
      `execution_context.network` policy, and a blocked one stops the script
      with a `{:shell, :network_blocked}` error. An allowed one still fails,
      because no Jido command implements it. `configure_network/2` is a no-op.

  ## Usage

      {:ok, sid} =
        Jido.Shell.ShellSession.start("ws1", backend: {Jido.Shell.Backend.Bash, %{}})

      Jido.Shell.ShellSession.run_command(sid, "for i in 1 2 3; do echo $i; done")

  Add `{:bash, "~> 0.6.0"}` to your application's dependencies to use this
  backend. Bash 0.6.0 includes `Bash.Session.signal/3` for cancellation.
  """

  @behaviour Jido.Shell.Backend

  alias Jido.Shell.Backend.Bash.Interpreter
  alias Jido.Shell.Error

  @default_task_supervisor Jido.Shell.CommandTaskSupervisor
  @cancel_wait_ms 2_000

  @impl true
  def init(config) when is_map(config) do
    with {:ok, session_pid} <- fetch_session_pid(config),
         workspace_id = Map.get(config, :workspace_id, ""),
         cwd = Map.get(config, :cwd, "/"),
         env = Map.get(config, :env, %{}),
         {:ok, interpreter} <- Interpreter.start(workspace_id, cwd, env, session_pid) do
      {:ok,
       %{
         interpreter: interpreter,
         session_pid: session_pid,
         task_supervisor: Map.get(config, :task_supervisor, @default_task_supervisor),
         workspace_id: workspace_id,
         cwd: cwd,
         env: env
       }}
    end
  end

  @impl true
  def execute(state, command, args, exec_opts)
      when is_binary(command) and is_list(args) and is_list(exec_opts) do
    line = command_line(command, args)
    %{session_pid: session_pid, interpreter: interpreter, cwd: previous_cwd} = state
    run_opts = Keyword.take(exec_opts, [:execution_context, :limits])

    task_fun = fn ->
      emit = &send(session_pid, {:command_event, &1})

      result =
        interpreter
        |> Interpreter.run(line, emit, run_opts)
        |> with_cwd_update(interpreter, previous_cwd)

      send(session_pid, {:command_finished, result})
      result
    end

    case Task.Supervisor.start_child(state.task_supervisor, task_fun) do
      {:ok, task_pid} -> {:ok, task_pid, state}
      {:error, reason} -> {:error, Error.command(:start_failed, %{reason: reason, line: line})}
    end
  end

  @impl true
  def cancel(state, command_ref) when is_pid(command_ref) do
    # Interrupt the foreground bash execution cooperatively so traps can run.
    :ok = Interpreter.interrupt(state.interpreter)
    _ = await_process_exit(command_ref, Map.get(state, :cancel_wait_ms, @cancel_wait_ms))

    # Kill the Task wrapper (may already be finishing after the signal).
    if Process.alive?(command_ref) do
      Process.exit(command_ref, :shutdown)
    end

    :ok
  end

  def cancel(_state, _command_ref), do: {:error, :invalid_command_ref}

  @impl true
  def terminate(state) do
    case Map.get(state, :interpreter) do
      %{pid: _} = interpreter -> Interpreter.stop(interpreter)
      _ -> :ok
    end
  end

  @impl true
  def cwd(state) do
    case Interpreter.cwd(state.interpreter) do
      {:ok, cwd} -> {:ok, cwd, %{state | cwd: cwd}}
      :error -> {:ok, state.cwd, state}
    end
  end

  @impl true
  def cd(state, path) when is_binary(path) do
    :ok = Interpreter.chdir(state.interpreter, path)
    {:ok, %{state | cwd: path}}
  end

  @impl true
  def configure_network(state, _policy), do: {:ok, state}

  # === private ===

  defp fetch_session_pid(config) do
    case Map.get(config, :session_pid) do
      pid when is_pid(pid) -> {:ok, pid}
      _ -> {:error, Error.session(:invalid_state_transition, %{reason: :missing_session_pid})}
    end
  end

  defp command_line(command, []), do: command
  defp command_line(command, args), do: Enum.join([command | args], " ")

  # After each command, pull the session's current working directory and, if it
  # changed, wrap the result in `{:state_update, %{cwd: new_cwd}}` so
  # `ShellSessionServer` applies the update and broadcasts `:cwd_changed`.
  defp with_cwd_update({:ok, nil}, interpreter, previous_cwd) do
    case Interpreter.cwd(interpreter) do
      {:ok, cwd} when cwd != previous_cwd -> {:ok, {:state_update, %{cwd: cwd}}}
      _ -> {:ok, nil}
    end
  end

  defp with_cwd_update(other, _interpreter, _previous_cwd), do: other

  defp await_process_exit(pid, timeout) when is_pid(pid) do
    ref = Process.monitor(pid)

    receive do
      {:DOWN, ^ref, :process, ^pid, _reason} -> :ok
    after
      timeout ->
        Process.demonitor(ref, [:flush])
        :timeout
    end
  end
end
