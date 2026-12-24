defmodule Jido.Realm.Host.Deploy.Artifact do
  @moduledoc "A versioned payload. Build and acceptance policy belong to the caller."
  @enforce_keys [:version, :kind, :snapshot]
  defstruct [:version, :kind, :snapshot]

  @type t :: %__MODULE__{
          version: String.t(),
          kind: :otp | :source,
          snapshot: Jido.Realm.Host.Deploy.Snapshot.t()
        }

  @doc "Creates an artifact with a valid version, payload kind, and snapshot."
  @spec new(term(), term(), term()) :: {:ok, t()} | {:error, :invalid_artifact}
  def new(kind, version, snapshot) when kind in [:otp, :source] do
    if is_binary(version) and Regex.match?(~r/\A[A-Za-z0-9][A-Za-z0-9._-]*\z/, version) and
         Jido.Realm.Host.Deploy.Snapshot.valid?(snapshot) do
      {:ok, %__MODULE__{kind: kind, version: version, snapshot: snapshot}}
    else
      {:error, :invalid_artifact}
    end
  end

  def new(_, _, _), do: {:error, :invalid_artifact}

  @doc "Checks the artifact fields and the snapshot content digest."
  @spec valid?(term()) :: boolean()
  def valid?(%__MODULE__{} = artifact) do
    match?({:ok, _}, new(artifact.kind, artifact.version, artifact.snapshot))
  end

  def valid?(_), do: false
end
