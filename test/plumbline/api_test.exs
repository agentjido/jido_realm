# Plumbline requires Elixir 1.20. Older test lanes do not load it, so these
# contracts compile to nothing there and run only where Plumbline is available.
unless Code.ensure_loaded?(Plumbline.APICase) do
  defmodule Plumbline.APICase do
    @moduledoc false
    defmacro __using__(_opts), do: quote(do: import(Plumbline.APICase))
    defmacro public_api(_module, _block), do: nil
  end
end

defmodule Jido.Realm.PublicAPITest do
  use Plumbline.APICase, async: true

  public_api Jido.Realm do
    @spec close(context(), realm()) :: :ok | {:error, term()}
    @spec close_port(context(), realm(), String.t()) :: :ok | {:error, term()}
    @spec coding_run(context(), realm(), :bash | :check | :grep, map()) :: result()
    @spec coding_run(context(), realm(), :bash | :check | :grep, map(), keyword()) :: result()
    @spec commands(context(), realm()) ::
            {:error, term()} | {:ok, [%{name: atom(), schema: map()}]}
    @spec copy(context(), {realm(), String.t()}, {realm(), String.t()}) :: result()
    @spec copy_stream(context(), {realm(), String.t()}, {realm(), String.t()}) :: result()
    @spec copy_stream(context(), {realm(), String.t()}, {realm(), String.t()}, keyword()) ::
            result()
    @spec exec(
            context(),
            realm(),
            Jido.Realm.Runner.runtime_name() | request(),
            String.t() | keyword()
          ) :: result()
    @spec exec(context(), realm(), Jido.Realm.Runner.runtime_name(), String.t(), keyword()) ::
            result()
    @spec exec(context(), realm(), request()) :: result()
    @spec expose_port(context(), realm(), String.t(), atom()) :: route_result()
    @spec expose_port(context(), realm(), String.t(), atom(), keyword()) :: route_result()
    @spec file(context(), realm(), atom(), String.t()) :: result()
    @spec file(context(), realm(), atom(), String.t(), term()) :: result() | term()
    @spec invoke(context(), realm(), atom(), term()) :: {:ok, {:value, term()}} | result()
    @spec move(context(), {realm(), String.t()}, {realm(), String.t()}) ::
            {:error, term()} | {:ok, %{path: String.t()}}
    @spec open(context(), realm()) :: {:error, term()} | {:ok, Jido.Realm.Session.info()}
    @spec publish_artifact(context(), realm(), String.t(), [String.t()]) ::
            {:error, term()} | {:ok, Jido.Realm.Artifacts.artifact_reference()}
    @spec run(context(), realm(), Jido.Realm.Runner.runtime_name(), String.t()) :: result()
    @spec run(context(), realm(), Jido.Realm.Runner.runtime_name(), String.t(), keyword()) ::
            result()
    @spec run_status(context(), realm(), String.t()) :: result()
    @spec save(context(), realm()) :: {:error, term()} | {:ok, map()}
    @spec save(context(), realm(), keyword()) :: {:error, term()} | {:ok, map()}
    @spec share_preview(context(), realm(), String.t(), pos_integer()) :: route_result()
    @spec start_checked_preview(context(), realm(), String.t() | atom(), String.t()) ::
            route_result()
    @spec start_preview(
            context(),
            realm(),
            Jido.Realm.Runner.runtime_name(),
            String.t() | atom(),
            keyword()
          ) :: route_result()
    @spec start_preview(context(), realm(), Jido.Realm.Runner.runtime_name(), String.t()) ::
            route_result()
    @spec start_run(context(), realm(), Jido.Realm.Runner.runtime_name(), String.t()) ::
            {:error, term()} | {:ok, %{id: String.t()}}
    @spec start_run(context(), realm(), Jido.Realm.Runner.runtime_name(), String.t(), keyword()) ::
            {:error, term()} | {:ok, %{id: String.t()}}
    @spec start_service(context(), realm(), atom()) ::
            {:error, term()} | {:ok, %{id: String.t(), ports: [atom()]}}
    @spec start_service(context(), realm(), atom(), keyword()) ::
            {:error, term()} | {:ok, %{id: String.t(), ports: [atom()]}}
    @spec stop_preview(context(), realm(), String.t()) :: :ok | {:error, term()}
    @spec stop_service(context(), realm(), String.t()) :: :ok | {:error, term()}
    @spec unshare_preview(context(), realm(), String.t()) :: :ok | {:error, term()}
    @type context() :: map()
    @type realm() :: String.t() | atom() | nil
    @type request() ::
            {:command, atom(), term()}
            | {:entrypoint, Jido.Realm.Runner.runtime_name(), String.t()}
            | {:shell, :bash, String.t()}
    @type result() :: {:error, term()} | {:ok, map()}
    @type route_result() :: {:error, term()} | {:ok, %{id: String.t(), url: String.t()}}
  end

  public_api Jido.Realm.Artifacts do
    @callback publish(term(), String.t(), bundle()) ::
                {:error, term()} | {:ok, artifact_reference()}
    @function child_spec: 1
    @spec publish(GenServer.server(), String.t(), bundle()) ::
            {:error, :artifact_capacity | :artifact_too_large | :invalid_artifact_bundle}
            | {:ok, artifact_reference()}
    @spec read(GenServer.server(), term(), String.t()) :: read_result()
    @spec read(GenServer.server(), term(), String.t(), String.t() | nil) :: read_result()
    @spec revoke(GenServer.server(), String.t()) :: :ok
    @spec start_link(keyword()) :: GenServer.on_start()
    @type artifact_reference() :: %{
            id: String.t(),
            revision: String.t(),
            entrypoint: String.t(),
            media_type: String.t()
          }
    @type bundle() :: %{optional(String.t()) => String.t()}
    @type read_result() ::
            {:error, :not_found}
            | {:ok, %{content: String.t(), headers: %{optional(String.t()) => String.t()}}}
  end

  public_api Jido.Realm.Coding do
    @spec file_actions() :: [module()]
    @spec guest_actions() :: [module()]
    @type reader() :: (atom(), String.t() -> {:error, term()} | {:ok, map()})
  end

  public_api Jido.Realm.Coding.Bash do
    @spec authoring_contract() :: map()
    @spec description() :: String.t() | nil
    @spec name() :: String.t()
    @spec output_schema() :: Jido.Action.schema()
    @spec run(map(), map()) :: Jido.Action.result()
    @spec schema() :: Jido.Action.schema()
    @spec validate_output(Jido.Action.Output.t() | map()) ::
            {:error, Jido.Error.ValidationError.t()} | {:ok, Jido.Action.Output.t() | map()}
    @spec validate_params(term()) :: {:error, term()} | {:ok, map()}
  end

  public_api Jido.Realm.Coding.Edit do
    @spec authoring_contract() :: map()
    @spec description() :: String.t() | nil
    @spec name() :: String.t()
    @spec output_schema() :: Jido.Action.schema()
    @spec run(map(), map()) :: Jido.Action.result()
    @spec schema() :: Jido.Action.schema()
    @spec validate_output(Jido.Action.Output.t() | map()) ::
            {:error, Jido.Error.ValidationError.t()} | {:ok, Jido.Action.Output.t() | map()}
    @spec validate_params(term()) :: {:error, term()} | {:ok, map()}
  end

  public_api Jido.Realm.Coding.Glob do
    @spec authoring_contract() :: map()
    @spec description() :: String.t() | nil
    @spec name() :: String.t()
    @spec output_schema() :: Jido.Action.schema()
    @spec run(map(), map()) :: Jido.Action.result()
    @spec schema() :: Jido.Action.schema()
    @spec validate_output(Jido.Action.Output.t() | map()) ::
            {:error, Jido.Error.ValidationError.t()} | {:ok, Jido.Action.Output.t() | map()}
    @spec validate_params(term()) :: {:error, term()} | {:ok, map()}
  end

  public_api Jido.Realm.Coding.Grep do
    @spec authoring_contract() :: map()
    @spec description() :: String.t() | nil
    @spec name() :: String.t()
    @spec output_schema() :: Jido.Action.schema()
    @spec run(map(), map()) :: Jido.Action.result()
    @spec schema() :: Jido.Action.schema()
    @spec validate_output(Jido.Action.Output.t() | map()) ::
            {:error, Jido.Error.ValidationError.t()} | {:ok, Jido.Action.Output.t() | map()}
    @spec validate_params(term()) :: {:error, term()} | {:ok, map()}
  end

  public_api Jido.Realm.Coding.Read do
    @spec authoring_contract() :: map()
    @spec description() :: String.t() | nil
    @spec name() :: String.t()
    @spec output_schema() :: Jido.Action.schema()
    @spec run(map(), map()) :: Jido.Action.result()
    @spec schema() :: Jido.Action.schema()
    @spec validate_output(Jido.Action.Output.t() | map()) ::
            {:error, Jido.Error.ValidationError.t()} | {:ok, Jido.Action.Output.t() | map()}
    @spec validate_params(term()) :: {:error, term()} | {:ok, map()}
  end

  public_api Jido.Realm.Coding.RunCheck do
    @spec authoring_contract() :: map()
    @spec description() :: String.t() | nil
    @spec name() :: String.t()
    @spec output_schema() :: Jido.Action.schema()
    @spec run(map(), map()) :: Jido.Action.result()
    @spec schema() :: Jido.Action.schema()
    @spec validate_output(Jido.Action.Output.t() | map()) ::
            {:error, Jido.Error.ValidationError.t()} | {:ok, Jido.Action.Output.t() | map()}
    @spec validate_params(term()) :: {:error, term()} | {:ok, map()}
  end

  public_api Jido.Realm.Coding.Write do
    @spec authoring_contract() :: map()
    @spec description() :: String.t() | nil
    @spec name() :: String.t()
    @spec output_schema() :: Jido.Action.schema()
    @spec run(map(), map()) :: Jido.Action.result()
    @spec schema() :: Jido.Action.schema()
    @spec validate_output(Jido.Action.Output.t() | map()) ::
            {:error, Jido.Error.ValidationError.t()} | {:ok, Jido.Action.Output.t() | map()}
    @spec validate_params(term()) :: {:error, term()} | {:ok, map()}
  end

  public_api Jido.Realm.Host do
    @opaque t: 0
    @spec batch(t(), [batch_step()]) ::
            {:error, Jido.Realm.Host.Error.t()} | {:ok, batch_report()}
    @spec cancel(t(), String.t()) :: mutation_result()
    @spec capture(t()) ::
            {:error, Jido.Realm.Host.Error.t()} | {:ok, Jido.VFS.Capture.t(), term()}
    @spec close(t()) :: mutation_result()
    @spec close(t(), keyword()) :: mutation_result()
    @spec connect(t(), String.t(), 1..65535) ::
            {:error, Jido.Realm.Host.Error.t()} | {:ok, port()}
    @spec delete(t(), String.t()) :: mutation_result()
    @spec file_view(t()) ::
            {:error, Jido.Realm.Host.Error.t()} | {:ok, Jido.Realm.Host.FileView.t()}
    @spec filesystem(t()) :: {:error, Jido.Realm.Host.Error.t()} | {:ok, Jido.VFS.filesystem()}
    @spec find(t()) :: {:error, Jido.Realm.Host.Error.t()} | {:ok, [Jido.Realm.Host.Entry.t()]}
    @spec find(t(), String.t()) ::
            {:error, Jido.Realm.Host.Error.t()} | {:ok, [Jido.Realm.Host.Entry.t()]}
    @spec find(t(), String.t(), keyword()) ::
            {:error, Jido.Realm.Host.Error.t()} | {:ok, [Jido.Realm.Host.Entry.t()]}
    @spec info(t()) :: {:error, Jido.Realm.Host.Error.t()} | {:ok, Jido.Realm.Host.Info.t()}
    @spec input(t(), String.t(), binary()) :: mutation_result()
    @spec list(t()) :: {:error, Jido.Realm.Host.Error.t()} | {:ok, [Jido.Realm.Host.Entry.t()]}
    @spec list(t(), String.t()) ::
            {:error, Jido.Realm.Host.Error.t()} | {:ok, [Jido.Realm.Host.Entry.t()]}
    @spec mkdir(t(), String.t()) :: mutation_result()
    @spec move(t(), String.t(), String.t()) :: mutation_result()
    @spec open() :: {:error, Jido.Realm.Host.Error.t()} | {:ok, t()}
    @spec open(keyword()) :: {:error, Jido.Realm.Host.Error.t()} | {:ok, t()}
    @spec output(t(), String.t()) :: {:error, Jido.Realm.Host.Error.t()} | {:ok, output_slice()}
    @spec output(t(), String.t(), non_neg_integer()) ::
            {:error, Jido.Realm.Host.Error.t()} | {:ok, output_slice()}
    @spec read(t(), String.t()) :: {:error, Jido.Realm.Host.Error.t()} | {:ok, binary()}
    @spec read(t(), String.t(), keyword()) ::
            {:error, Jido.Realm.Host.Error.t()}
            | {:ok, binary(), file_revision()}
            | {:ok, binary()}
    @spec read_chunk(t(), String.t(), non_neg_integer(), pos_integer()) ::
            {:error, Jido.Realm.Host.Error.t()} | {:ok, binary()}
    @spec recover_command(atom(), Jido.Realm.Host.CommandRef.t(), :inspect | :stop | :wait) ::
            {:error, Jido.Realm.Host.Error.t()} | {:ok, recovered_command()}
    @spec recover_command(
            atom(),
            Jido.Realm.Host.CommandRef.t(),
            :inspect | :stop | :wait,
            keyword()
          ) ::
            {:error, Jido.Realm.Host.Error.t()} | {:ok, recovered_command()}
    @spec replace(t(), Jido.VFS.Capture.t(), keyword()) ::
            {:error, Jido.Realm.Host.Error.t()} | {:ok, term()}
    @spec run(t(), String.t() | [String.t(), ...]) ::
            {:error, Jido.Realm.Host.Error.t()} | {:ok, Jido.Realm.Host.Execution.t()}
    @spec run(t(), String.t() | [String.t(), ...], keyword()) ::
            {:error, Jido.Realm.Host.Error.t()} | {:ok, Jido.Realm.Host.Execution.t()}
    @spec save(t()) :: {:error, Jido.Realm.Host.Error.t()} | {:ok, Jido.Realm.Host.Snapshot.t()}
    @spec shell(t()) :: {:error, Jido.Realm.Host.Error.t()} | {:ok, String.t()}
    @spec start_session(t()) :: {:error, Jido.Realm.Host.Error.t()} | {:ok, String.t()}
    @spec start_session(t(), keyword()) :: {:error, Jido.Realm.Host.Error.t()} | {:ok, String.t()}
    @spec stop_session(t()) :: mutation_result()
    @spec write(t(), String.t(), iodata()) :: mutation_result()
    @spec write(t(), String.t(), iodata(), keyword()) :: mutation_result()
    @spec write_stream(t(), String.t(), Enumerable.t()) :: mutation_result()
    @type batch_report() ::
            %{
              status: :halted,
              results: [:ok | Jido.Realm.Host.Execution.t()],
              failure: %{
                index: pos_integer(),
                result: Jido.Realm.Host.Error.t() | Jido.Realm.Host.Execution.t()
              }
            }
            | %{status: :completed, results: [:ok | Jido.Realm.Host.Execution.t()]}
    @type batch_step() ::
            {:mkdir, String.t()}
            | {:run, [String.t(), ...], keyword()}
            | {:write, String.t(), iodata()}
    @type file_revision() :: String.t()
    @type mutation_result() :: :ok | {:error, Jido.Realm.Host.Error.t()}
    @type output_slice() :: %{
            bytes: binary(),
            next_offset: non_neg_integer(),
            dropped_bytes: non_neg_integer(),
            done?: boolean()
          }
    @type recovered_command() ::
            %{status: :exited, exit_status: non_neg_integer()}
            | %{status: :running, exit_status: nil}
  end

  public_api Jido.Realm.Host.CommandRef do
    @spec new(Jido.Realm.Host.InfrastructureRef.t() | map(), String.t()) ::
            {:error, [Zoi.Error.t()]} | {:ok, t()}
    @spec parse(term()) :: {:error, [Zoi.Error.t()]} | {:ok, t()}
    @spec schema() :: Zoi.schema()
    @type t() :: %{
            kind: String.t(),
            format: 1,
            infrastructure: Jido.Realm.Host.InfrastructureRef.t(),
            command_id: String.t()
          }
  end

  public_api Jido.Realm.Host.Deploy do
    @spec apply(GenServer.server(), Jido.Realm.Host.Deploy.Plan.t()) ::
            {:error, term()} | {:ok, String.t()}
    @spec await(GenServer.server(), String.t()) ::
            {:error, :operation_not_found | {:timeout, String.t()}} | {:ok, map()}
    @spec await(GenServer.server(), String.t(), non_neg_integer()) ::
            {:error, :operation_not_found | {:timeout, String.t()}} | {:ok, map()}
    @spec connect(Jido.Realm.Host.Deploy.Target.t()) :: {:error, term()} | {:ok, pid()}
    @spec inspect(GenServer.server()) :: {:error, term()} | {:ok, map()}
    @spec prepare(GenServer.server(), Jido.Realm.Host.Deploy.Artifact.t()) ::
            {:error, term()} | {:ok, Jido.Realm.Host.Deploy.Plan.t()}
    @spec prepare(GenServer.server(), Jido.Realm.Host.Deploy.Artifact.t(), keyword()) ::
            {:error, term()} | {:ok, Jido.Realm.Host.Deploy.Plan.t()}
    @spec recover(GenServer.server(), String.t(), Jido.Realm.Host.Deploy.Artifact.t()) ::
            {:error, term()} | {:ok, Jido.Realm.Host.Deploy.Plan.t()}
    @spec recover(GenServer.server(), String.t(), Jido.Realm.Host.Deploy.Artifact.t(), keyword()) ::
            {:error, term()} | {:ok, Jido.Realm.Host.Deploy.Plan.t()}
    @spec source_target(Jido.Realm.Host.Sandbox.t(), String.t()) ::
            {:error, term()} | {:ok, Jido.Realm.Host.Deploy.Target.t()}
    @spec source_target(Jido.Realm.Host.Sandbox.t(), String.t(), keyword()) ::
            {:error, term()} | {:ok, Jido.Realm.Host.Deploy.Target.t()}
    @spec status(GenServer.server(), String.t()) :: {:error, :operation_not_found} | {:ok, map()}
  end

  public_api Jido.Realm.Host.Deploy.Artifact do
    @spec new(term(), term(), term()) :: {:error, :invalid_artifact} | {:ok, t()}
    @spec valid?(term()) :: boolean()
    @struct kind: :required, snapshot: :required, version: :required
    @type t() :: %Jido.Realm.Host.Deploy.Artifact{
            kind: :otp | :source,
            snapshot: Jido.Realm.Host.Deploy.Snapshot.t(),
            version: String.t()
          }
  end

  public_api Jido.Realm.Host.Deploy.OTP do
    @spec call(Jido.Realm.Host.Deploy.Target.t(), module(), atom(), [term()]) ::
            {:error, term()} | {:ok, term()}
    @spec execute(
            Jido.Realm.Host.Deploy.Target.t(),
            Jido.Realm.Host.Deploy.Plan.t(),
            Jido.Realm.Host.Deploy.Source.notify()
          ) :: {:error, term()} | {:ok, map()} | {:recovery_required, term()}
    @spec inspect(Jido.Realm.Host.Deploy.Target.t()) ::
            {:error, term()} | {:ok, %{identity: map(), runtime: map()}}
    @spec reconnect(Jido.Realm.Host.Deploy.Target.t()) ::
            {:error, {:reconnect, term()}} | {:ok, Jido.Realm.Host.Deploy.Target.t()}
    @spec start(
            Jido.Realm.Host.Sandbox.t(),
            String.t(),
            Jido.Realm.Host.Deploy.Artifact.t(),
            keyword()
          ) :: {:error, term()} | {:ok, Jido.Realm.Host.Deploy.Target.t()}
    @spec start(Jido.Realm.Host.Sandbox.t(), String.t(), Jido.Realm.Host.Deploy.Artifact.t()) ::
            {:error, term()} | {:ok, Jido.Realm.Host.Deploy.Target.t()}
  end

  public_api Jido.Realm.Host.Deploy.Plan do
    @struct artifact: :required,
            expected: :required,
            id: :required,
            preflight: :optional,
            recipe: :optional,
            recovery_of: :optional,
            target: :required,
            verify: :optional
    @type t() :: %Jido.Realm.Host.Deploy.Plan{
            artifact: Jido.Realm.Host.Deploy.Artifact.t(),
            expected: map(),
            id: String.t(),
            preflight: term(),
            recipe: Jido.Realm.Host.Deploy.Recipe.t() | nil,
            recovery_of: String.t() | nil,
            target: String.t(),
            verify: term()
          }
  end

  public_api Jido.Realm.Host.Deploy.Recipe do
    @spec valid?(term()) :: boolean()
    @struct prepare: :optional, service: :optional, verify: :optional
    @type command() :: {String.t(), [String.t()], keyword()} | {String.t(), [String.t()]}
    @type t() :: %Jido.Realm.Host.Deploy.Recipe{
            prepare: [command()],
            service: map() | nil,
            verify: command() | nil
          }
  end

  public_api Jido.Realm.Host.Deploy.Snapshot do
    @spec from_capture(Jido.VFS.Capture.t()) :: {:error, :invalid_capture} | {:ok, t()}
    @spec from_capture(Jido.VFS.Capture.t(), keyword()) :: {:error, :invalid_capture} | {:ok, t()}
    @spec from_directory(Path.t()) :: {:error, directory_error()} | {:ok, t()}
    @spec from_directory(Path.t(), keyword()) :: {:error, directory_error()} | {:ok, t()}
    @spec from_saved(Jido.Realm.Host.Snapshot.t() | map(), keyword()) ::
            {:error, term()} | {:ok, t()}
    @spec new(map()) :: {:error, :invalid_snapshot} | {:ok, t()}
    @spec new(map(), keyword()) :: {:error, :invalid_snapshot} | {:ok, t()}
    @spec project(t(), Jido.Realm.Host.Sandbox.t(), String.t()) :: :ok | {:error, term()}
    @spec valid?(term()) :: boolean()
    @spec valid_path?(term()) :: boolean()
    @spec verify(t(), Path.t()) :: :ok | {:error, :content_mismatch}
    @spec verify_tracked(t(), Jido.Realm.Host.Sandbox.t(), String.t()) :: :ok | {:error, term()}
    @spec verify_tracked(t(), Path.t()) :: :ok | {:error, {:source_changed, String.t()}}
    @struct digest: :required, directories: :optional, entries: :required, id: :required
    @type directory_error() :: :invalid_snapshot | File.posix() | {:unsupported_file, String.t()}
    @type entry() :: %{bytes: binary(), mode: 420 | 493}
    @type t() :: %Jido.Realm.Host.Deploy.Snapshot{
            digest: String.t(),
            directories: [String.t()] | nil,
            entries: %{required(String.t()) => entry()},
            id: term()
          }
  end

  public_api Jido.Realm.Host.Deploy.Source do
    @spec execute(Jido.Realm.Host.Deploy.Target.t(), Jido.Realm.Host.Deploy.Plan.t(), notify()) ::
            {:error, %{phase: :prepare, reason: term()}}
            | {:ok, map()}
            | {:recovery_required, %{phase: :activate | :verify, reason: term()}}
    @spec inspect(Jido.Realm.Host.Deploy.Target.t()) ::
            {:error, term()}
            | {:ok, %{identity: map(), runtime: nil | {:error, term()} | {:ok, map()}}}
    @type notify() :: (atom(), term() -> term())
  end

  public_api Jido.Realm.Host.Deploy.Target do
    @struct id: :optional,
            kind: :required,
            name: :required,
            path: :required,
            roles: :optional,
            sandbox: :required,
            service: :optional,
            stage: :optional
    @type t() :: %Jido.Realm.Host.Deploy.Target{
            id: term(),
            kind: :otp | :source,
            name: String.t(),
            path: String.t(),
            roles: [atom()],
            sandbox: Jido.Realm.Host.Sandbox.t(),
            service: term(),
            stage: atom()
          }
  end

  public_api Jido.Realm.Host.Entry do
    @struct kind: :required, mode: :optional, path: :required, size: :optional
    @type t() :: %Jido.Realm.Host.Entry{
            kind: :directory | :file,
            mode: term(),
            path: String.t(),
            size: nil | non_neg_integer()
          }
  end

  public_api Jido.Realm.Host.Error do
    @struct code: :required,
            details: :optional,
            message: :required,
            operation: :required,
            resource: :optional
    @type t() :: %Jido.Realm.Host.Error{
            code: atom(),
            details: map(),
            message: String.t(),
            operation: atom(),
            resource: String.t() | nil
          }
  end

  public_api Jido.Realm.Host.Execution do
    @struct after_files: :required,
            command: :required,
            duration_ms: :required,
            exit_status: :optional,
            files: :required,
            id: :required,
            output: :optional,
            status: :required,
            truncated: :optional
    @type t() :: %Jido.Realm.Host.Execution{
            after_files: Jido.Realm.Host.FileView.t() | nil | {:error, Jido.Realm.Host.Error.t()},
            command: String.t() | [String.t(), ...],
            duration_ms: non_neg_integer(),
            exit_status: integer() | nil,
            files: Jido.Realm.Host.FileView.t() | nil,
            id: String.t(),
            output: binary(),
            status: :cancelled | :exited | :timed_out,
            truncated: boolean()
          }
  end

  public_api Jido.Realm.Host.FileView do
    @spec check(term(), t()) ::
            :ok | {:error, :invalid_file_view | :stale_file_view | :unversioned_file_view}
    @spec digest(Enumerable.t()) :: String.t()
    @struct kind: :required, owner: :required, path: :required, revision: :required
    @type t() :: %Jido.Realm.Host.FileView{
            kind: atom(),
            owner: term(),
            path: term(),
            revision: term()
          }
  end

  public_api Jido.Realm.Host.Handle do
    @struct id: :required, lifetime: :required
    @type t() :: %Jido.Realm.Host.Handle{
            id: String.t(),
            lifetime: pid() | {:profile, {pid(), reference()}}
          }
  end

  public_api Jido.Realm.Host.Info do
    @struct active_execution_id: :optional,
            capabilities: :optional,
            command_limits: :optional,
            id: :required,
            infrastructure: :optional,
            owner: :required,
            phase: :optional,
            policy: :required,
            session: :required
    @type phase() ::
            :batching
            | :closing
            | :finding
            | :lease_revoked
            | :quiescence_unknown
            | :ready
            | :running
            | :saving
            | :writing
    @type t() :: %Jido.Realm.Host.Info{
            active_execution_id: String.t() | nil,
            capabilities: %{:provider => atom(), optional(atom()) => term()} | nil,
            command_limits: %{timeout_ms: pos_integer(), output_limit: non_neg_integer()} | nil,
            id: String.t(),
            infrastructure: Jido.Realm.Host.InfrastructureRef.t() | nil,
            owner: pid(),
            phase: nil | phase(),
            policy: Jido.Realm.Host.Policy.t(),
            session: :running | :stopped
          }
  end

  public_api Jido.Realm.Host.InfrastructureRef do
    @spec new(String.t(), String.t()) :: {:error, [Zoi.Error.t()]} | {:ok, t()}
    @spec parse(term()) :: {:error, [Zoi.Error.t()]} | {:ok, t()}
    @spec schema() :: Zoi.schema()
    @type t() :: %{kind: String.t(), format: 1, provider: String.t(), resource_id: String.t()}
  end

  public_api Jido.Realm.Host.Policy do
    @spec authorize(t(), atom()) :: :ok | {:error, {:policy_denied, atom()}}
    @spec validate(term()) :: :ok | {:error, :invalid_policy}
    @type action() :: :execute | :import | :read | :recover | :save | :write
    @type preset() :: :full_access | :read_only | :workspace_write
    @type t() :: [action()] | preset()
  end

  public_api Jido.Realm.Host.Profile do
    @spec schema() :: Zoi.schema()
    @type t() :: %{
            :provider => atom() | {module(), term()},
            :policy => Jido.Realm.Host.Policy.t(),
            :discovery => map(),
            :limits => map(),
            :require => map(),
            optional(atom()) => term()
          }
  end

  public_api Jido.Realm.Host.Provider do
    @callback capture(term(), %{entries: pos_integer(), bytes: pos_integer()}) ::
                {:error, reason()} | {:ok, Jido.VFS.Capture.t()}
    @callback file(term(), file_request()) ::
                :ok | {:error, reason()} | {:ok, [Jido.Realm.Host.Entry.t()] | binary()}
    @callback provision(lease(), settings(), Jido.VFS.Capture.t() | nil) ::
                {:error, reason()}
                | {:ok, term(), capabilities(), Jido.Realm.Host.InfrastructureRef.t()}
                | {:ok, term(), capabilities()}
    @callback recover_command(
                Jido.Realm.Host.CommandRef.t(),
                :inspect | :stop | :wait,
                pos_integer(),
                term()
              ) :: {:error, reason()} | {:ok, :running | {:exited, non_neg_integer()}}
    @callback release(lease(), term()) :: :ok | {:error, reason()}
    @callback run(term(), command()) :: {:error, reason()} | {:ok, command_result()}
    @optional_callbacks recover_command: 4
    @spec check_revision({:error, term()} | {:ok, binary()}, String.t()) :: :ok | {:error, term()}
    @spec content_revision(iodata()) :: String.t()
    @type capabilities() :: %{
            :tree_access => :read_only | :read_write,
            optional(:isolation) => :container | :gvisor | :mediated | :process,
            optional(:network) => :disabled | :host,
            optional(:cancellation) => :container | :cooperative | :direct_child | :process_group,
            optional(:runtime_limits) => map()
          }
    @type command() :: %{
            :id => String.t(),
            :argv => [String.t(), ...],
            :cwd => path(),
            :timeout_ms => pos_integer(),
            :output_limit => non_neg_integer(),
            :emit => (binary() -> :ok),
            :stop_reason => (-> :cancelled | :timed_out | nil),
            optional(:command) => Jido.Realm.Host.CommandRef.t()
          }
    @type command_result() :: :cancelled | :timed_out | {:exited, non_neg_integer()}
    @type file_request() ::
            {:check_write, path()}
            | {:delete, path()}
            | {:list, path(), limit()}
            | {:mkdir, path()}
            | {:move, path(), path()}
            | {:read, path(), limit()}
            | {:read, path(), non_neg_integer(), pos_integer()}
            | {:write, path(), binary(), :any | {:revision, String.t()}}
    @type lease() :: %{
            id: String.t(),
            workspace_id: String.t(),
            controller: pid(),
            infrastructure: Jido.Realm.Host.InfrastructureRef.t() | nil
          }
    @type limit() :: :infinity | non_neg_integer()
    @type path() :: String.t()
    @type reason() :: atom() | {:unsupported_capability, atom()}
    @type settings() :: %{
            options: term(),
            tree_access: :read_only | :read_write,
            require: map(),
            limits: map()
          }
  end

  public_api Jido.Realm.Host.Sandbox do
    @spec attach(String.t()) :: error() | {:ok, t()}
    @spec authorize(t(), atom()) :: :ok | error()
    @spec call(t(), String.t(), module(), atom(), [term()]) :: error() | {:ok, term()}
    @spec call(t(), String.t(), module(), atom(), [term()], timeout()) :: error() | {:ok, term()}
    @spec capabilities(t()) :: error() | map()
    @spec close(t()) :: :ok
    @spec destroy(t()) :: :ok | error() | {:error, File.posix(), Path.t()}
    @spec exec(t(), String.t(), [String.t()]) :: error() | {:ok, map()}
    @spec exec(t(), String.t(), [String.t()], keyword()) :: error() | {:ok, map()}
    @spec file_view(t()) :: error() | {:ok, Jido.Realm.Host.FileView.t()}
    @spec file_view(t(), String.t()) :: error() | {:ok, Jido.Realm.Host.FileView.t()}
    @spec info(t()) :: error() | {:ok, %{sandbox: t(), services: %{optional(term()) => map()}}}
    @spec location(t(), String.t()) ::
            error() | {:ok, %{id: {String.t(), String.t()}, path: String.t(), sandbox: t()}}
    @spec mkdir(t(), String.t()) :: :ok | error()
    @spec mkdir(t(), String.t(), boolean()) :: :ok | error()
    @spec move(t(), String.t(), String.t()) :: :ok | error()
    @spec open() :: error() | {:ok, t()}
    @spec open(keyword()) :: error() | {:ok, t()}
    @spec path(t(), String.t()) :: error() | {:ok, String.t()}
    @spec read(t(), String.t()) :: error() | {:ok, binary()}
    @spec read_link(t(), String.t()) :: error() | {:ok, String.t()}
    @spec release_files(t(), String.t(), String.t()) ::
            error() | {:ok, Jido.Realm.Host.Sandbox.OTP.release()}
    @spec release_files(t(), String.t(), String.t(), boolean()) ::
            error() | {:ok, Jido.Realm.Host.Sandbox.OTP.release()}
    @spec replace_link(t(), String.t(), String.t(), String.t()) :: :ok | error()
    @spec service_status(t(), String.t()) :: error() | {:ok, map()}
    @spec start_service(t(), map()) :: error() | {:ok, String.t()}
    @spec stop_service(t(), String.t()) :: :ok | error()
    @spec verify_files(
            t(),
            String.t(),
            Jido.Realm.Host.Sandbox.Files.entries(),
            boolean(),
            [String.t()] | nil
          ) :: :ok | error()
    @spec verify_files(t(), String.t(), Jido.Realm.Host.Sandbox.Files.entries()) :: :ok | error()
    @spec verify_files(t(), String.t(), Jido.Realm.Host.Sandbox.Files.entries(), boolean()) ::
            :ok | error()
    @spec write(t(), String.t(), iodata()) :: :ok | error()
    @spec write(t(), String.t(), iodata(), 420 | 493) :: :ok | error()
    @struct checkout_key: :optional,
            deployment: :optional,
            id: :required,
            pid: :required,
            provider: :optional,
            root: :required
    @type error() :: {:error, term()}
    @type t() :: %Jido.Realm.Host.Sandbox{
            checkout_key: String.t() | nil,
            deployment: term(),
            id: String.t(),
            pid: pid(),
            provider: atom(),
            root: String.t()
          }
  end

  public_api Jido.Realm.Host.Sandbox.Backend do
    @callback destroy(state()) :: :ok | {:error, term()}
    @callback finish_service(state(), service(), integer()) :: {:error, term()} | {:ok, service()}
    @callback open(Jido.Realm.Host.Sandbox.t(), keyword()) ::
                {:error, term()} | {:ok, state(), map()}
    @callback start_service(state(), map()) ::
                {:error, :quiescence_unknown, service()} | {:error, term()} | {:ok, service()}
    @callback stop_service(state(), service()) :: :ok | {:error, term()}
    @type service() :: map()
    @type state() :: term()
  end

  public_api Jido.Realm.Host.Sandbox.Backends.AppleContainer do
  end

  public_api Jido.Realm.Host.Sandbox.Backends.Docker do
  end

  public_api Jido.Realm.Host.Sandbox.Backends.Local do
  end

  public_api Jido.Realm.Host.Schemas do
    @spec command_schema() :: term()
    @spec path_schema() :: term()
    @spec relative_path?(term()) :: boolean()
    @spec validate_command(String.t()) :: {:error, term()} | {:ok, String.t()}
    @spec validate_path(String.t()) :: {:error, term()} | {:ok, String.t()}
    @spec validate_workspace_id(String.t()) :: {:error, term()} | {:ok, String.t()}
    @spec workspace_id_schema() :: term()
  end

  public_api Jido.Realm.Host.Snapshot do
    @spec new(String.t(), String.t()) :: {:error, [Zoi.Error.t()]} | {:ok, t()}
    @spec parse(term()) :: {:error, [Zoi.Error.t()]} | {:ok, t()}
    @spec schema() :: Zoi.schema()
    @type t() :: %{kind: String.t(), format: 1, store: String.t(), digest: String.t()}
  end

  public_api Jido.Realm.Memory do
    @function child_spec: 1
    @spec start_link() :: Agent.on_start()
    @spec start_link(keyword()) :: Agent.on_start()
  end

  public_api Jido.Realm.Placement do
  end

  public_api Jido.Realm.Plugin do
    @macro realms: 1
    @spec decode_authoring_data(term(), Jido.Catalog.source()) :: {:error, term()} | {:ok, term()}
    @spec encode_authoring_data(map(), Jido.Catalog.source()) :: {:error, term()} | {:ok, term()}
    @spec endpoint_kinds() :: [atom()]
    @spec endpoints(map()) :: [map()]
    @spec id() :: String.t()
    @spec verify(map(), map()) :: :ok | {:error, term()}
    @spec verify_connection(map(), map()) :: :ok | {:error, term()}
    @spec vsn() :: pos_integer()
  end

  public_api Jido.Realm.Preview do
    @callback prepare(Jido.Realm.Provider.lease(), term()) :: {:error, term()} | {:ok, term()}
    @callback running?(term()) :: boolean()
    @callback start(term(), Jido.Realm.Runner.request()) ::
                {:error, term(), term()} | {:error, term()} | {:ok, term(), target()}
    @callback stop(term(), term()) :: :ok | {:error, term()}
    @callback verified_source?(term()) :: boolean()
    @optional_callbacks running?: 1
    @optional_callbacks verified_source?: 1
    @spec public_target(GenServer.server(), String.t()) :: {:error, term()} | {:ok, target()}
    @spec target(GenServer.server(), String.t(), term()) :: {:error, term()} | {:ok, target()}
    @type prepared() :: %{
            module: module(),
            state: term(),
            base: String.t(),
            viewers: MapSet.t(),
            sharing: %{base: String.t(), max_ttl: pos_integer()} | nil
          }
    @type target() :: %{host: String.t(), port: pos_integer()}
  end

  public_api Jido.Realm.Profile do
    @callback requirements() :: t()
    @struct execution_controls: :optional, optional: :optional, required: :optional
    @type t() :: %Jido.Realm.Profile{
            execution_controls: %{required(atom()) => [atom()]},
            optional: [atom()],
            required: [atom()]
          }
  end

  public_api Jido.Realm.Provider do
    @callback close(lease(), options :: term()) :: :ok | {:error, :unknown | term()}
    @callback open(options :: term()) :: {:error, term()} | {:ok, lease()}
    @callback save(lease(), verified_tree :: String.t() | nil) :: {:error, term()} | {:ok, map()}
    @optional_callbacks save: 2
    @type lease() :: %{
            :binding => {module(), term()},
            :capabilities => map(),
            :placement => term(),
            optional(:ownership) => :borrowed | :owned,
            optional(:runners) => %{required(atom()) => {module(), term()}}
          }
  end

  public_api Jido.Realm.Provider.SharedCheckout do
  end

  public_api Jido.Realm.Provider.Sprite do
  end

  public_api Jido.Realm.Provider.VFS do
  end

  public_api Jido.Realm.RemoteFiles do
    @callback fetch(client :: term(), scope :: term(), path :: String.t()) ::
                {:error, atom()} | {:ok, %{content: binary(), revision: String.t()}}
    @callback mutate(client :: term(), scope :: term(), path :: String.t(), request :: map()) ::
                :ok | {:error, atom()} | {:ok, %{commit: String.t()}}
    @callback reconcile(
                client :: term(),
                scope :: term(),
                path :: String.t(),
                request_id :: String.t()
              ) :: {:error, atom()} | {:ok, %{outcome: :applied | :rejected}}
    @optional_callbacks reconcile: 4
  end

  public_api Jido.Realm.Runner do
    @callback controls(term()) :: [atom()]
    @callback execute(term(), request(), :all | [atom()]) :: {:error, term()} | {:ok, result()}
    @callback prepare(atom(), Jido.Realm.Provider.lease(), term()) ::
                {:error, term()} | {:ok, term()}
    @optional_callbacks controls: 1
    @spec provides_controls?(module(), term(), [atom()]) :: boolean()
    @type drafts() :: %{optional(String.t()) => {binary(), String.t() | nil}}
    @type grants() :: :all | [atom()]
    @type request() :: %{
            :id => String.t(),
            :runtime => atom(),
            :entrypoint => String.t(),
            :cwd => String.t(),
            :args => [String.t()],
            :inputs => [String.t()] | nil,
            :timeout_ms => pos_integer(),
            optional(:resource_id) => String.t(),
            optional(:outputs) => [String.t()],
            optional(:on_output) => (binary(), boolean() -> any())
          }
    @type result() :: %{
            :status =>
              :failed
              | :publication_failed
              | :resource_limit
              | :setup_failed
              | :succeeded
              | :test_failed
              | :timed_out,
            :exit_code => nil | non_neg_integer(),
            :output => String.t(),
            :truncated => boolean(),
            :published => [String.t()],
            optional(:publication_error) => term()
          }
    @type runtime_name() :: String.t() | atom()
  end

  public_api Jido.Realm.Runner.AppleContainer do
  end

  public_api Jido.Realm.Runner.CodingContainer do
  end

  public_api Jido.Realm.Runner.Docker do
  end

  public_api Jido.Realm.Runner.Lua do
  end

  public_api Jido.Realm.Session do
    @function child_spec: 1
    @spec close(GenServer.server()) :: :ok | {:error, term()}
    @spec close(GenServer.server(), profile()) :: :ok | {:error, term()}
    @spec open(GenServer.server()) :: {:error, term()} | {:ok, info()}
    @spec open(GenServer.server(), profile()) :: {:error, term()} | {:ok, info()}
    @spec reconcile_run(GenServer.server(), String.t()) ::
            {:error, term()} | {:ok, %{id: String.t(), status: :stopped}}
    @spec start_link(keyword()) :: GenServer.on_start()
    @type grants() :: :all | [atom()]
    @type info() :: %{id: String.t(), capabilities: [atom()]}
    @type profile() :: :configured | Jido.Realm.Profile.t()
    @type result() :: {:error, term()} | {:ok, map()}
    @type route_result() :: {:error, term()} | {:ok, %{id: String.t(), url: String.t()}}
  end

  public_api Mix.Tasks.JidoRealm.Doctor do
  end

  public_api Mix.Tasks.JidoRealm.Install do
  end
end
