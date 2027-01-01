defmodule Jido.Realm.Host.InfrastructureRef do
  @moduledoc "A durable provider and resource identity for host-managed infrastructure."

  @type t :: %{
          kind: String.t(),
          format: 1,
          provider: String.t(),
          resource_id: String.t()
        }

  @doc "Returns the schema for the durable reference."
  @spec schema() :: Zoi.schema()
  def schema do
    Zoi.map(
      %{
        kind: Zoi.literal("infrastructure"),
        format: Zoi.literal(1),
        provider: provider_schema(),
        resource_id: Jido.Realm.Host.Schemas.durable_id_schema()
      },
      coerce: true,
      unrecognized_keys: :error
    )
  end

  @doc false
  @spec provider_schema() :: Zoi.schema()
  def provider_schema, do: Zoi.string() |> Zoi.regex(~r/\A[A-Za-z0-9_-]{1,128}\z/)

  @doc "Builds a reference from a provider name and its resource ID."
  @spec new(String.t(), String.t()) :: {:ok, t()} | {:error, [Zoi.Error.t()]}
  def new(provider, resource_id),
    do: parse(%{kind: "infrastructure", format: 1, provider: provider, resource_id: resource_id})

  @doc "Validates a reference, including one decoded from JSON."
  @spec parse(term()) :: {:ok, t()} | {:error, [Zoi.Error.t()]}
  def parse(value), do: Zoi.parse(schema(), value)
end
