defmodule Jido.Shell.Backend.Local do
  @moduledoc """
  Local backend implementation that uses `CommandRunner` and `Task.Supervisor`.
  """

  @behaviour Jido.Shell.Backend

  alias Jido.Shell.CommandRunner
  alias Jido.Shell.Error
  alias Jido.Shell.ShellSession.State

  @default_task_supervisor Jido.Shell.CommandTaskSupervisor

  @impl true
  def init(config) when is_map(config) do
    with {:ok, session_pid} <- fetch_session_pid(config),
         {:ok, workspace_id} <- fetch_workspace_id(config) do
      {:ok,
       %{
         session_pid: session_pid,
         session_id: Map.get(config, :session_id, ""),
         workspace_id: workspace_id,
         meta: Map.get(config, :meta, %{}),
         task_supervisor: Map.get(config, :task_supervisor, @default_task_supervisor),
         cwd: Map.get(config, :cwd, "/"),
         env: Map.get(config, :env, %{})
       }}
    end
  end

  @impl true
  def execute(state, command, args, exec_opts)
      when is_binary(command) and is_list(args) and is_list(exec_opts) do
    command_state = command_state(state, exec_opts)
    line = command_line(command, args)
    runtime_opts = Keyword.take(exec_opts, [:execution_context])

    case Task.Supervisor.start_child(state.task_supervisor, fn ->
           CommandRunner.run(state.session_pid, command_state, line, runtime_opts)
         end) do
      {:ok, task_pid} -> {:ok, task_pid, state}
      {:error, _} = error -> error
    end
  end

  @impl true
  def cancel(state, command_ref) when is_pid(command_ref) do
    case Task.Supervisor.terminate_child(state.task_supervisor, command_ref) do
      :ok -> :ok
      {:error, :not_found} -> :ok
    end
  end

  def cancel(_state, _command_ref), do: {:error, :invalid_command_ref}

  @impl true
  def terminate(_state), do: :ok

  @impl true
  def cwd(state), do: {:ok, state.cwd, state}

  @impl true
  def cd(state, path) when is_binary(path), do: {:ok, %{state | cwd: path}}

  @impl true
  def configure_network(state, _policy), do: {:ok, state}

  defp fetch_session_pid(config) do
    case Map.get(config, :session_pid) do
      pid when is_pid(pid) -> {:ok, pid}
      _ -> {:error, Error.session(:invalid_state_transition, %{reason: :missing_session_pid})}
    end
  end

  defp fetch_workspace_id(config) do
    case Map.get(config, :workspace_id) do
      id when is_binary(id) and id != "" -> {:ok, id}
      _ -> {:error, Error.session(:invalid_state_transition, %{reason: :missing_workspace_id})}
    end
  end

  # Commands get a fresh state built from the session's identity and this
  # command's directory and environment, not the server's internal state.
  defp command_state(state, exec_opts) do
    %State{
      id: state.session_id,
      workspace_id: state.workspace_id,
      cwd: binary_or(Keyword.get(exec_opts, :dir), state.cwd),
      env: map_or(Keyword.get(exec_opts, :env), state.env),
      meta: state.meta
    }
  end

  defp binary_or(value, _default) when is_binary(value), do: value
  defp binary_or(_value, default), do: default

  defp map_or(value, _default) when is_map(value), do: value
  defp map_or(_value, default), do: default

  defp command_line(command, []), do: command
  defp command_line(command, args), do: Enum.join([command | args], " ")
end
