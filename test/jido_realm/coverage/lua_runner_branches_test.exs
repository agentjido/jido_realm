defmodule Jido.Realm.Coverage.LuaRunnerBranchesTest do
  use ExUnit.Case, async: true

  alias Jido.Realm.{Local, Runner}
  alias Jido.Realm.Runner.Lua

  @moduletag :tmp_dir

  defmodule ScriptedFiles do
    @moduledoc false
    # A file backend whose reads of chosen paths block or stop the caller.

    def run(%{test: test}, :read, "block.txt", _) do
      send(test, {:blocked, self()})

      receive do
        :never -> {:ok, ""}
      end
    end

    def run(_, :read, "crash.txt", _), do: exit(:backend_crashed)
    def run(%{source: source}, :read, "main.lua", _), do: {:ok, source}
    def run(_, _, _, _), do: {:error, :not_found}
  end

  defp request(opts \\ []) do
    {:ok, request} = Runner.request(:lua, "main.lua", opts)
    request
  end

  defp run_lua(root, source, opts \\ []) do
    File.write!(Path.join(root, "main.lua"), source)
    Lua.execute({Local, root}, request(opts), :all)
  end

  test "prepare refuses a runtime other than lua" do
    lease = %{binding: :binding, capabilities: %{files: true, revisions: true}}

    assert Lua.prepare(:bash, lease, []) == {:error, :unsupported_runtime}
  end

  test "an evaluation over the heap limit reports resource_limit", %{tmp_dir: root} do
    source = """
    local chunks = {}
    for i = 1, 100000 do
      chunks[i] = string.rep("x", 60000) .. i
    end
    """

    assert run_lua(root, source, timeout_ms: 20_000) ==
             {:ok,
              %{
                status: :resource_limit,
                exit_code: nil,
                output: "Lua memory limit exceeded",
                truncated: false,
                published: []
              }}
  end

  test "an evaluation process that exits abnormally reports a failed run" do
    binding = {ScriptedFiles, %{source: ~s|realm.read("crash.txt")|}}

    assert Lua.execute(binding, request(), :all) ==
             {:ok,
              %{
                status: :failed,
                exit_code: nil,
                output: "Lua evaluation stopped unexpectedly",
                truncated: false,
                published: []
              }}
  end

  test "an exit signal from another linked process kills the evaluation and re-raises the exit" do
    test = self()
    binding = {ScriptedFiles, %{test: test, source: ~s|realm.read("block.txt")|}}

    spawn(fn ->
      partner = spawn_link(fn -> receive do: (:stop -> exit(:partner_failed)) end)
      send(test, {:partner, partner})

      try do
        send(test, {:returned, Lua.execute(binding, request(timeout_ms: 20_000), :all)})
      catch
        :exit, reason -> send(test, {:exited, reason, Process.flag(:trap_exit, false)})
      end
    end)

    assert_receive {:partner, partner}, 5_000
    assert_receive {:blocked, evaluator}, 5_000
    evaluator_monitor = Process.monitor(evaluator)

    send(partner, :stop)

    assert_receive {:exited, :partner_failed, false}, 5_000
    assert_receive {:DOWN, ^evaluator_monitor, :process, ^evaluator, :killed}, 5_000
    refute_received {:returned, _}
  end

  test "realm.read without a path fails the run", %{tmp_dir: root} do
    assert {:ok, %{status: :failed, exit_code: 1, output: output, published: []}} =
             run_lua(root, "realm.read()")

    assert output =~ "Realm read requires a path"
  end

  test "realm.write with a non-string value fails the run without writing",
       %{tmp_dir: root} do
    assert {:ok, %{status: :failed, exit_code: 1, output: output, published: []}} =
             run_lua(root, ~s|realm.write("out.txt", 5)|)

    assert output =~ "Realm write requires a path and text"
    refute File.exists?(Path.join(root, "out.txt"))
  end

  test "an entrypoint over the file limit is rejected before evaluation", %{tmp_dir: root} do
    assert run_lua(root, "-- " <> :binary.copy("x", 65_536)) == {:error, :input_limit}
  end

  test "a missing entrypoint is reported as not_found", %{tmp_dir: root} do
    assert Lua.execute({Local, root}, request(), :all) == {:error, :not_found}
  end

  test "print renders numbers, booleans, nil, and other values", %{tmp_dir: root} do
    assert {:ok, %{status: :succeeded, exit_code: 0, output: output}} =
             run_lua(root, ~s|print(7, true, nil, {}, "text")|)

    assert output == "7\ttrue\tnil\t<value>\ttext\n"
  end
end
