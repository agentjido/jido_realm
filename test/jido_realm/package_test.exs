defmodule Jido.Realm.PackageTest do
  use ExUnit.Case, async: true

  test "Realm owns the Shell and VFS modules and starts their services once" do
    for app <- [:jido_shell, :jido_vfs] do
      refute List.keymember?(Application.loaded_applications(), app, 0)
    end

    modules = Application.spec(:jido_realm, :modules)

    for module <- [Jido.Realm.Host, Jido.Shell.CommandRunner, Jido.VFS.Adapter.InMemory] do
      assert module in modules
    end

    children = Supervisor.which_children(Jido.Realm.Supervisor)

    for name <- [
          Jido.VFS.Registry,
          Jido.Shell.VFS.MountTable,
          Jido.Shell.SessionRegistry,
          Jido.Shell.SessionSupervisor
        ] do
      assert [{^name, pid, _, _}] = Enum.filter(children, &(elem(&1, 0) == name))
      assert Process.whereis(name) == pid
    end
  end
end
