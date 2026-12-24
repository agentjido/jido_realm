defmodule Jido.Realm.Host.CommandRef do
  @moduledoc "A durable identity for a command on host-managed infrastructure."

  alias Jido.Realm.Host.InfrastructureRef

  @schema Zoi.map(
            %{
              kind: Zoi.literal("command"),
              format: Zoi.literal(1),
              infrastructure: InfrastructureRef.schema(),
              command_id: Jido.Realm.Host.Schemas.durable_id_schema()
            },
            coerce: true,
            unrecognized_keys: :error
          )

  @type t :: %{
          kind: String.t(),
          format: 1,
          infrastructure: InfrastructureRef.t(),
          command_id: String.t()
        }

  @doc "Returns the schema for the durable reference."
  @spec schema() :: Zoi.schema()
  def schema, do: @schema

  @doc "Builds a reference from a resource reference and provider command ID."
  @spec new(InfrastructureRef.t() | map(), String.t()) ::
          {:ok, t()} | {:error, [Zoi.Error.t()]}
  def new(infrastructure, command_id),
    do:
      parse(%{kind: "command", format: 1, infrastructure: infrastructure, command_id: command_id})

  @doc "Validates a reference, including one decoded from JSON."
  @spec parse(term()) :: {:ok, t()} | {:error, [Zoi.Error.t()]}
  def parse(value), do: Zoi.parse(@schema, value)
end
