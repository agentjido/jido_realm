defmodule Jido.Shell.Command.Bash do
  @moduledoc """
  Runs a Bash script in the Jido.Shell sandbox.

  Each call starts a fresh interpreter, the same one `Jido.Shell.Backend.Bash`
  uses, with the session's working directory and environment. Loops, pipes,
  and variables work as in Bash. Registered Jido commands run against the
  session's virtual filesystem, external binaries are blocked, and network
  commands follow the command's `execution_context.network` policy.

  A script's final working directory becomes the session's. Variables it sets
  stay in the script, as with `bash -c`.

  ## Usage

      bash -c "mkdir docs; write docs/hello.txt hello; cat docs/hello.txt"
      bash /scripts/setup.sh
  """

  @behaviour Jido.Shell.Command

  alias Jido.Shell.Backend.Bash.Interpreter

  @impl true
  def name, do: "bash"

  @impl true
  def summary, do: "Run a Bash script in the shell sandbox"

  @impl true
  def schema do
    Zoi.map(%{
      args: Zoi.array(Zoi.string()) |> Zoi.default([])
    })
  end

  @impl true
  def run(state, args, emit) do
    with {:ok, script} <- load_script(state, args.args),
         {:ok, interpreter} <- Interpreter.start(state.workspace_id, state.cwd, state.env) do
      watcher = stop_when_down(self(), interpreter)

      try do
        execution_context = Map.get(state.meta, :execution_context, %{})

        with {:ok, nil} <-
               Interpreter.run(interpreter, script, emit, execution_context: execution_context) do
          cwd_update(state.cwd, Interpreter.cwd(interpreter))
        end
      after
        Process.exit(watcher, :kill)
        Interpreter.stop(interpreter)
      end
    end
  end

  # The command process can be killed at its runtime limit, which skips
  # `after`, so a watcher stops the interpreter when the command goes down.
  defp stop_when_down(owner, interpreter) do
    spawn(fn ->
      ref = Process.monitor(owner)

      receive do
        {:DOWN, ^ref, :process, ^owner, _reason} -> Interpreter.stop(interpreter)
      end
    end)
  end

  defp cwd_update(cwd, {:ok, cwd}), do: {:ok, nil}
  defp cwd_update(_cwd, {:ok, new_cwd}), do: {:ok, {:state_update, %{cwd: new_cwd}}}
  defp cwd_update(_cwd, :error), do: {:ok, nil}

  defp load_script(_state, []),
    do:
      {:error,
       Jido.Shell.Error.validation("bash", [
         %{message: "usage: bash -c \"<script>\" | bash <file>"}
       ])}

  defp load_script(_state, ["-c"]),
    do:
      {:error,
       Jido.Shell.Error.validation("bash", [
         %{message: "usage: bash -c \"<script>\" | bash <file>"}
       ])}

  defp load_script(_state, ["-c", script]), do: {:ok, script}

  defp load_script(_state, ["-c" | _]),
    do:
      {:error,
       Jido.Shell.Error.validation("bash", [
         %{message: "usage: bash -c \"<script>\" | bash <file>"}
       ])}

  defp load_script(state, [path]) do
    path = resolve_path(state.cwd, path)
    Jido.Shell.VFS.read_file(state.workspace_id, path)
  end

  defp load_script(_state, _),
    do:
      {:error,
       Jido.Shell.Error.validation("bash", [
         %{message: "usage: bash -c \"<script>\" | bash <file>"}
       ])}

  defp resolve_path(_cwd, "/" <> _ = path), do: Path.expand(path)
  defp resolve_path(cwd, path), do: Path.join(cwd, path) |> Path.expand()
end
