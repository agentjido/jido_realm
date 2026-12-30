defmodule Jido.Shell.Backend.Bash.Interpreter do
  @moduledoc false

  # The one Bash interpreter in Jido.Shell. `Jido.Shell.Backend.Bash` keeps a
  # session for the life of a shell session; the Local backend's `bash`
  # command starts one per call. Both run scripts through `run/4`, so the
  # command policy, the virtual filesystem, limits, and the network policy
  # apply the same way on either path.

  unless Code.ensure_loaded?(Bash.Session) do
    @compile {:no_warn_undefined, [Bash, Bash.Session, Bash.ExecutionResult]}
  end

  alias Jido.Shell.Backend.Bash.JidoInterop
  alias Jido.Shell.Backend.Bash.VfsAdapter
  alias Jido.Shell.Backend.OutputLimiter
  alias Jido.Shell.Error
  alias Jido.Shell.Limits
  alias Jido.Shell.Sandbox.NetworkPolicy

  @policy_registry Jido.Shell.Backend.Bash.PolicyRegistry
  @cancel_grace_ms 1_000
  @cancel_wait_ms 2_000
  @forwarded_args 16

  # Sandbox-safe defaults that keep the `:bash` library from seeding session
  # variables with values read from the host (`HOME`, `PATH`, ...).
  @sandbox_env_defaults %{
    "HOME" => "/",
    "PATH" => "",
    "MACHTYPE" => "beam-unknown-elixir"
  }

  @type session :: %{pid: pid(), policy_key: reference()}

  @doc false
  @spec start(String.t(), String.t(), map(), pid()) :: {:ok, session()} | {:error, Error.t()}
  def start(workspace_id, cwd, env, owner) do
    policy_key = make_ref()

    env =
      @sandbox_env_defaults
      |> Map.merge(env)
      |> Map.put("JIDO_WORKSPACE_ID", workspace_id)

    # Scripts cannot change the filesystem config, and subshells inherit it,
    # so it carries the workspace and the key for the per-command policy.
    opts = [
      id: "jido-shell-#{System.unique_integer([:positive])}",
      filesystem: {VfsAdapter, %{workspace_id: workspace_id, policy_key: policy_key}},
      working_dir: cwd,
      env: env,
      command_policy: [commands: :no_external],
      apis: [JidoInterop]
    ]

    # `Bash.Session.new/1` registers each session under a new atom, so start
    # the session under the library's supervisor directly.
    with :ok <- ensure_dep_available(),
         {:ok, pid} <- start_session(opts, owner),
         :ok <- install_prelude(pid) do
      {:ok, %{pid: pid, policy_key: policy_key}}
    end
  end

  @doc false
  @spec stop(session()) :: :ok
  def stop(%{pid: pid}), do: stop_pid(pid)

  @doc false
  @spec cwd(session()) :: {:ok, String.t()} | :error
  def cwd(%{pid: pid}) do
    case safe_call(pid, &Bash.Session.get_cwd/1) do
      {:ok, cwd} when is_binary(cwd) -> {:ok, cwd}
      _ -> :error
    end
  end

  @doc false
  @spec chdir(session(), String.t()) :: :ok
  def chdir(%{pid: pid}, path) do
    _ = safe_call(pid, fn pid -> Bash.Session.chdir(pid, path) end)
    :ok
  end

  @doc false
  @spec interrupt(session()) :: :ok
  def interrupt(%{pid: pid}), do: signal(pid)

  @doc """
  Runs `script` and waits for it to finish.

  Output reaches `emit` as `{:output, chunk}` and `{:output_stderr, chunk}`
  events, called in the calling process. Options are `:execution_context`,
  whose `:network` policy applies to network commands in the script, and
  `:limits`. A network policy violation stops the script.
  """
  @spec run(session(), String.t(), Jido.Shell.Command.emit(), keyword()) ::
          {:ok, nil} | {:error, Error.t()}
  def run(%{pid: pid, policy_key: key}, script, emit, opts \\ []) do
    limits = Keyword.get(opts, :limits, %Limits{})

    with {:ok, ast} <- parse(script),
         :ok <- register_policy(key, Keyword.get(opts, :execution_context, %{})) do
      try do
        owner = self()
        output = make_ref()

        on_output = fn
          {:stdout, data} -> send(owner, {output, {:output, data}})
          {:stderr, data} -> send(owner, {output, {:output_stderr, data}})
          _ -> :ok
        end

        {:ok, exec} = Bash.Session.execute_async(pid, ast, on_output: on_output)

        await(exec, %{
          output: output,
          key: key,
          emit: emit,
          script: script,
          limits: limits,
          emitted: 0,
          deadline: deadline(limits.max_runtime_ms)
        })
      after
        Registry.unregister(@policy_registry, key)
      end
    end
  end

  @doc """
  Checks a network command line against the policy of the command running
  in the session that owns `filesystem`, and reports a violation to it.
  Without a running command, the default policy denies network access.
  """
  @spec network_check(term(), String.t()) :: :ok | {:error, Error.t()}
  def network_check({VfsAdapter, %{policy_key: key}}, line) do
    {owner, context} =
      case Registry.lookup(@policy_registry, key) do
        [{owner, context}] -> {owner, context}
        [] -> {nil, %{}}
      end

    case NetworkPolicy.enforce(line, context) do
      :ok ->
        :ok

      {:error, error} ->
        if owner, do: send(owner, {key, {:policy_violation, error}})
        stop_script()
        {:error, error}
    end
  end

  def network_check(_filesystem, line), do: NetworkPolicy.enforce(line, %{})

  # Interop handlers, subshells, and pipelines run in the script's execution
  # task, which checks for `{:cancel, signal}` before each statement. Queuing
  # one stops the script before anything after the blocked command runs, as
  # if the session had been signalled. The owner's cancel covers the rest.
  defp stop_script, do: send(self(), {:cancel, :sigint})

  defp await(exec, run) do
    %{output: output, key: key} = run
    exec_ref = exec.ref
    monitor = exec.monitor

    receive do
      {^output, event} ->
        case emit_limited(event, run) do
          {:ok, run} ->
            await(exec, run)

          {:error, error} ->
            cancel(exec, run)
            {:error, error}
        end

      {^key, {:policy_violation, error}} ->
        cancel(exec, run)
        {:error, error}

      {^exec_ref, result} ->
        Process.demonitor(monitor, [:flush])
        flush_output(run)
        bash_result(result, run.script)

      {:DOWN, ^monitor, :process, _pid, reason} ->
        {:error, Error.command(:crashed, %{line: run.script, reason: reason})}
    after
      remaining(run.deadline) ->
        cancel(exec, run)

        {:error,
         Error.command(:runtime_limit_exceeded, %{
           line: run.script,
           max_runtime_ms: run.limits.max_runtime_ms
         })}
    end
  end

  defp emit_limited(event, %{limits: %Limits{max_output_bytes: nil}} = run) do
    run.emit.(event)
    {:ok, run}
  end

  defp emit_limited({_stream, chunk} = event, run) do
    bytes = chunk |> IO.iodata_to_binary() |> byte_size()

    case OutputLimiter.check(bytes, run.emitted, run.limits.max_output_bytes) do
      {:ok, emitted} ->
        run.emit.(event)
        {:ok, %{run | emitted: emitted}}

      {:limit_exceeded, %Error{} = error} ->
        {:error, error}
    end
  end

  defp flush_output(%{output: output} = run) do
    receive do
      {^output, event} ->
        case emit_limited(event, run) do
          {:ok, run} -> flush_output(run)
          {:error, _} -> :ok
        end
    after
      0 -> :ok
    end
  end

  # Interrupt the script so its traps can run, then wait for it to settle.
  defp cancel(exec, %{output: output}) do
    _ = signal(exec.session)
    exec_ref = exec.ref

    receive do
      {^exec_ref, _result} -> :ok
    after
      @cancel_wait_ms -> :ok
    end

    Process.demonitor(exec.monitor, [:flush])
    discard(output)
  end

  defp discard(output) do
    receive do
      {^output, _event} -> discard(output)
    after
      0 -> :ok
    end
  end

  defp register_policy(key, execution_context) do
    case Registry.register(@policy_registry, key, execution_context) do
      {:ok, _owner} -> :ok
      {:error, reason} -> {:error, Error.command(:start_failed, %{reason: reason})}
    end
  end

  defp deadline(nil), do: nil
  defp deadline(ms), do: System.monotonic_time(:millisecond) + ms

  defp remaining(nil), do: :infinity
  defp remaining(deadline), do: max(deadline - System.monotonic_time(:millisecond), 0)

  defp bash_result({status, execution}, line) when status in [:ok, :error, :exit, :exec] do
    case exit_code(execution) do
      0 ->
        {:ok, nil}

      nil when status == :error ->
        {:error, Error.command(:exit_code, %{exit_code: 1, line: line})}

      nil ->
        {:ok, nil}

      code ->
        {:error, Error.command(:exit_code, %{exit_code: code, line: line})}
    end
  end

  defp bash_result(other, line),
    do: {:error, Error.command(:exit_code, %{exit_code: 1, line: line, result: other})}

  defp exit_code(%{exit_code: code}) when is_integer(code), do: code

  defp exit_code(execution) do
    Bash.ExecutionResult.exit_code(execution)
  rescue
    _ -> nil
  end

  defp parse(script) do
    case Bash.parse(script) do
      {:ok, ast} ->
        {:ok, ast}

      {:error, error} ->
        {:error, Error.command(:syntax_error, %{line: script, reason: inspect(error)})}
    end
  end

  defp ensure_dep_available do
    if Code.ensure_loaded?(Bash.Session) do
      :ok
    else
      {:error, Error.command(:start_failed, %{reason: :bash_dep_unavailable})}
    end
  end

  defp start_session(opts, owner) do
    child =
      Supervisor.child_spec({Bash.Session, opts}, start: {__MODULE__, :start_link, [opts, owner]})

    case DynamicSupervisor.start_child(Bash.SessionSupervisor, child) do
      {:ok, pid} -> {:ok, pid}
      {:error, reason} -> {:error, Error.command(:start_failed, %{reason: reason})}
    end
  end

  # Run in the supervisor: the owner can die even before start_child returns.
  # Monitoring an already dead owner also delivers DOWN.
  @doc false
  @spec start_link(keyword(), pid()) :: GenServer.on_start()
  def start_link(opts, owner) do
    with {:ok, pid} <- Bash.Session.start_link(opts) do
      spawn(fn ->
        owner_ref = Process.monitor(owner)
        session_ref = Process.monitor(pid)

        receive do
          {:DOWN, ^owner_ref, :process, ^owner, _} -> stop_pid(pid)
          {:DOWN, ^session_ref, :process, ^pid, _} -> :ok
        end
      end)

      {:ok, pid}
    end
  end

  defp install_prelude(pid) do
    with {:ok, ast} <- prelude_ast(),
         {:ok, _} <- Bash.Session.execute(pid, ast, []) do
      :ok
    else
      {:error, reason} ->
        stop_pid(pid)
        {:error, Error.command(:start_failed, %{reason: {:prelude_failed, reason}})}

      _ ->
        :ok
    end
  end

  # Parse the static prelude at compile time. Parsing all the shims on the
  # first command can consume its entire runtime limit before the script runs.
  #
  # The bash library implements neither aliases nor a separate "$@" (it
  # expands like "$*"), so each familiar name is a shell function that
  # forwards its positional parameters one by one to the `jido.*` interop
  # handler. Calls with more than @forwarded_args arguments fall back to an
  # unquoted $@, which re-splits arguments that contain spaces. The bash
  # builtins handle `bash`, `help`, and the session's own `cd` and `pwd`; a
  # `cd` state update from inside a shell function would not reach it. Network commands go through the
  # network policy check; external commands are blocked by the command policy.
  if Code.ensure_loaded?(Bash) do
    shim = fn name, target ->
      branches =
        Enum.map_join(0..@forwarded_args, " ", fn count ->
          args = Enum.map_join(1..count//1, "", &~s( "${#{&1}}"))
          "#{count}) #{target}#{args};;"
        end)

      "#{name}() { case $# in #{branches} *) #{target} $@;; esac; }"
    end

    commands =
      Jido.Shell.Command.Registry.commands()
      |> Map.keys()
      |> Enum.reject(&(&1 in ~w(bash help cd pwd)))
      |> Enum.sort()
      |> Enum.map(&shim.(&1, "jido.#{&1}"))

    network = Enum.map(NetworkPolicy.network_commands(), &shim.(&1, "jido.network_command #{&1}"))

    @prelude Bash.parse(Enum.join(commands ++ network, "\n"))
  else
    @prelude {:error, :bash_dep_unavailable}
  end

  defp prelude_ast, do: @prelude

  defp signal(pid) when is_pid(pid) do
    if Process.alive?(pid), do: Bash.Session.signal(pid, :sigint, grace: @cancel_grace_ms)
    :ok
  rescue
    _ -> :ok
  catch
    _, _ -> :ok
  end

  defp stop_pid(pid) do
    if Process.alive?(pid), do: Bash.Session.stop(pid)
    :ok
  rescue
    _ -> :ok
  catch
    _, _ -> :ok
  end

  defp safe_call(pid, fun) when is_pid(pid) do
    if Process.alive?(pid), do: {:ok, fun.(pid)}, else: {:error, :dead}
  rescue
    _ -> {:error, :call_failed}
  catch
    _, _ -> {:error, :call_failed}
  end
end
