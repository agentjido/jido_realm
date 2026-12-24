defmodule Jido.Realm.Host.Deploy do
  @moduledoc """
  Explicit deployment recipes for named targets.

  OTP releases and source snapshots share planning, operation identity, status,
  and recovery. Workspace policy controls deployment. Acceptance belongs to the calling application.
  Results stay in controller memory. A lost controller requires runtime inspection.
  """
  alias Jido.Realm.Host.Deploy.{Artifact, Plan, Server, Target}

  @doc "Connects to the controller for a target. Conflicting target definitions are refused."
  @spec connect(Target.t()) :: {:ok, pid()} | {:error, term()}
  def connect(%Target{} = target) do
    with {:ok, location} <- Jido.Realm.Host.Sandbox.location(target.sandbox, target.path) do
      canonical = %{target | id: location.id, path: location.path, sandbox: location.sandbox}

      case DynamicSupervisor.start_child(
             Jido.Realm.Host.Deploy.Supervisor,
             {Server, {location.id, canonical}}
           ) do
        {:ok, pid} ->
          {:ok, pid}

        {:error, {:already_started, pid}} ->
          if GenServer.call(pid, :target) == canonical,
            do: {:ok, pid},
            else: {:error, :target_conflict}

        error ->
          error
      end
    end
  end

  @doc "Creates a source target and its shared directory in the sandbox."
  @spec source_target(Jido.Realm.Host.Sandbox.t(), String.t()) ::
          {:ok, Target.t()} | {:error, term()}
  @spec source_target(Jido.Realm.Host.Sandbox.t(), String.t(), keyword()) ::
          {:ok, Target.t()} | {:error, term()}
  def source_target(sandbox, name, opts \\ []) do
    path = Keyword.get(opts, :path, name)

    with :ok <- Jido.Realm.Host.Sandbox.authorize(sandbox, :deploy),
         {:ok, location} <- Jido.Realm.Host.Sandbox.location(sandbox, path),
         :ok <- Jido.Realm.Host.Sandbox.mkdir(sandbox, location.path),
         :ok <- Jido.Realm.Host.Sandbox.mkdir(sandbox, Path.join(location.path, "shared")) do
      {:ok,
       %Target{
         id: location.id,
         name: name,
         sandbox: location.sandbox,
         kind: :source,
         path: location.path,
         stage: Keyword.get(opts, :stage, :local),
         roles: Keyword.get(opts, :roles, [:app])
       }}
    end
  end

  @doc "Reads the target identity, runtime state, and any operation blocking deployment."
  @spec inspect(GenServer.server()) :: {:ok, map()} | {:error, term()}
  def inspect(session), do: GenServer.call(session, :inspect)

  @doc "Creates a plan bound to the current target observation. It does not apply the plan."
  @spec prepare(GenServer.server(), Artifact.t()) :: {:ok, Plan.t()} | {:error, term()}
  @spec prepare(GenServer.server(), Artifact.t(), keyword()) ::
          {:ok, Plan.t()} | {:error, term()}
  def prepare(session, %Artifact{} = artifact, opts \\ []),
    do: GenServer.call(session, {:prepare, artifact, opts}, 15_000)

  @doc "Starts the supplied plan after its target preconditions pass."
  @spec apply(GenServer.server(), Plan.t()) :: {:ok, String.t()} | {:error, term()}
  def apply(session, plan), do: GenServer.call(session, {:apply, plan})
  @doc "Reads the recorded status and evidence for an operation."
  @spec status(GenServer.server(), String.t()) :: {:ok, map()} | {:error, :operation_not_found}
  def status(session, id), do: GenServer.call(session, {:status, id})

  @doc """
  Prepares a new explicit transition after a finished deployment.

  A blocked target accepts only the ID in `controller.blocked_by`, from
  `inspect/1`. A blocked source target requires a recipe with a verify command.
  """
  @spec recover(GenServer.server(), String.t(), Artifact.t()) ::
          {:ok, Plan.t()} | {:error, term()}
  @spec recover(GenServer.server(), String.t(), Artifact.t(), keyword()) ::
          {:ok, Plan.t()} | {:error, term()}
  def recover(session, operation_id, %Artifact{} = artifact, opts \\ []) do
    GenServer.call(session, {:recover, operation_id, artifact, opts}, 15_000)
  end

  @doc "Waits for an operation. A timeout does not cancel execution."
  @spec await(GenServer.server(), String.t()) ::
          {:ok, map()} | {:error, :operation_not_found | {:timeout, String.t()}}
  @spec await(GenServer.server(), String.t(), non_neg_integer()) ::
          {:ok, map()} | {:error, :operation_not_found | {:timeout, String.t()}}
  def await(session, id, timeout \\ 30_000),
    do: wait(session, id, System.monotonic_time(:millisecond) + timeout)

  defp wait(session, id, deadline) do
    case status(session, id) do
      {:ok, %{status: :running}} ->
        if System.monotonic_time(:millisecond) < deadline do
          Process.sleep(20)
          wait(session, id, deadline)
        else
          {:error, {:timeout, id}}
        end

      result ->
        result
    end
  end
end
