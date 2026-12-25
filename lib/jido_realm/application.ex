defmodule Jido.Realm.Application do
  @moduledoc false
  use Application

  @doc "Starts the VFS registry, the Shell session tree and the Realm controllers."
  @spec start(Application.start_type(), term()) :: {:ok, pid()} | {:error, term()}
  def start(_, _) do
    Supervisor.start_link(
      [
        Jido.VFS.Registry,
        {Jido.Shell.VFS.MountTable, []},
        {Registry, keys: :unique, name: Jido.Shell.SessionRegistry},
        {Registry, keys: :unique, name: Jido.Shell.Backend.Bash.PolicyRegistry},
        {DynamicSupervisor, strategy: :one_for_one, name: Jido.Shell.SessionSupervisor},
        {DynamicSupervisor, strategy: :one_for_one, name: Jido.Shell.FilesystemSupervisor},
        {Task.Supervisor, name: Jido.Shell.CommandTaskSupervisor},
        {Registry, keys: :unique, name: Jido.Realm.Host.Sandbox.Registry},
        {DynamicSupervisor, strategy: :one_for_one, name: Jido.Realm.Host.Sandbox.Supervisor},
        {DynamicSupervisor,
         strategy: :one_for_one, name: Jido.Realm.Host.ProviderLease.Supervisor},
        {Task.Supervisor, name: Jido.Realm.Host.ProfileSession.Tasks},
        {DynamicSupervisor,
         strategy: :one_for_one, name: Jido.Realm.Host.ProfileSession.Supervisor},
        {Registry, keys: :unique, name: Jido.Realm.Host.Deploy.Registry},
        {DynamicSupervisor, strategy: :one_for_one, name: Jido.Realm.Host.Deploy.Supervisor},
        {Task.Supervisor, name: Jido.Realm.Host.Deploy.Tasks}
      ],
      strategy: :one_for_one,
      name: Jido.Realm.Supervisor
    )
  end
end
