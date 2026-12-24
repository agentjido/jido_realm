defmodule Mix.Tasks.JidoRealm.InstallTest do
  use ExUnit.Case, async: true
  import Igniter.Test

  test "points users of the standalone packages to the migration guide" do
    test_project()
    |> Igniter.compose_task("jido_realm.install", [])
    |> assert_has_notice(&(&1 =~ "Remove any :jido_vfs or :jido_shell dependency"))
  end
end
