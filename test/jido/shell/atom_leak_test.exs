defmodule Jido.Shell.AtomLeakTest do
  use ExUnit.Case, async: true

  @sessions 100

  # The test VM runs thousands of other tests that load modules and create
  # atoms, so the count is measured in a fresh node that runs only Realm.
  test "dynamic workspace/session identifiers do not create unbounded atoms" do
    args = Enum.flat_map(:code.get_path(), &[~c"-pa", &1])
    {:ok, peer, _node} = :peer.start_link(%{connection: :standard_io, args: args})

    try do
      {:ok, _} = :peer.call(peer, Application, :ensure_all_started, [:jido_realm], 30_000)
      start_and_stop_sessions(peer, 1)
      before_count = :peer.call(peer, :erlang, :system_info, [:atom_count])
      start_and_stop_sessions(peer, @sessions)
      after_count = :peer.call(peer, :erlang, :system_info, [:atom_count])

      assert after_count - before_count <= 3
    after
      :peer.stop(peer)
    end
  end

  defp start_and_stop_sessions(peer, count) do
    for _ <- 1..count do
      workspace_id = "atom_ws_#{System.unique_integer([:positive])}"

      {:ok, session_id} = shell_call(peer, :start_with_vfs, [workspace_id])
      :ok = shell_call(peer, :stop, [session_id])

      :ok = shell_call(peer, :teardown_workspace, [workspace_id])
    end
  end

  defp shell_call(peer, function, args),
    do: :peer.call(peer, Jido.Shell.ShellSession, function, args)
end
