if Code.ensure_loaded?(Igniter) do
  defmodule Mix.Tasks.JidoRealm.Install do
    @shortdoc "Install Jido Realm in an application"
    @moduledoc """
    #{@shortdoc}.

    Run it through Igniter:

    ```sh
    mix igniter.install jido_realm
    ```

    Realm starts the `Jido.VFS` registry and the `Jido.Shell` session tree
    with its own application, so the installer adds no configuration.
    """

    use Igniter.Mix.Task

    @impl Igniter.Mix.Task
    def info(_argv, _composing_task) do
      %Igniter.Mix.Task.Info{group: :jido_realm, example: "mix jido_realm.install"}
    end

    @impl Igniter.Mix.Task
    def igniter(igniter) do
      Igniter.add_notice(igniter, """
      Jido Realm has been installed. It provides Jido.VFS and Jido.Shell.

      Remove any :jido_vfs or :jido_shell dependency and move their
      configuration to :jido_realm. See the migration guide:
      https://hexdocs.pm/jido_realm/migrating-from-shell-and-vfs.html
      """)
    end
  end
else
  defmodule Mix.Tasks.JidoRealm.Install do
    @shortdoc "Install Jido Realm in an application | Install `igniter` to use"
    @moduledoc """
    #{@shortdoc}.

    Add `{:igniter, "~> 0.7"}` and run `mix igniter.install jido_realm`.
    """

    use Mix.Task

    @impl Mix.Task
    def run(_argv) do
      Mix.shell().error("""
      The task 'jido_realm.install' requires igniter. Please install igniter and try again.

      For more information, see: https://hexdocs.pm/igniter/readme.html#installation
      """)

      exit({:shutdown, 1})
    end
  end
end
