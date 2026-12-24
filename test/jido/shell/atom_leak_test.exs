defmodule Jido.Shell.AtomLeakTest do
  use Jido.Shell.Case, async: false

  alias Jido.Shell.ShellSession

  @sessions 100

  # Processes left by other suites can create atoms while this test runs. A
  # leak adds at least one atom per session in every window, so the quietest
  # window stays below the session count only when sessions do not leak.
  test "dynamic workspace/session identifiers do not create unbounded atoms" do
    start_and_stop_sessions(1)

    {deltas, ids} =
      Enum.map_reduce(1..3, [], fn _window, ids ->
        before_count = :erlang.system_info(:atom_count)
        window_ids = start_and_stop_sessions(@sessions)
        {:erlang.system_info(:atom_count) - before_count, window_ids ++ ids}
      end)

    assert Enum.min(deltas) < @sessions

    for id <- ids do
      assert_raise ArgumentError, fn -> String.to_existing_atom(id) end
    end
  end

  defp start_and_stop_sessions(count) do
    Enum.flat_map(1..count, fn _ ->
      workspace_id = "atom_ws_#{System.unique_integer([:positive])}"
      {:ok, session_id} = ShellSession.start_with_vfs(workspace_id)
      :ok = ShellSession.stop(session_id)
      :ok = ShellSession.teardown_workspace(workspace_id)
      [workspace_id, session_id]
    end)
  end
end
