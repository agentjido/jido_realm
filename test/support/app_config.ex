defmodule Jido.Realm.TestSupport.AppConfig do
  @moduledoc """
  Registers named host profiles and snapshot stores for one test.

  `:profiles` and `:stores` are application-wide maps. Each test adds entries
  under names from `unique/1` and removes them when it exits. A global lock
  serializes the updates, so async tests never overwrite each other's entries.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc "Returns a profile (atom) or store (string) name that no other test uses."
  @spec unique(atom() | String.t()) :: atom() | String.t()
  def unique(name) when is_atom(name), do: :"#{name}_#{System.unique_integer([:positive])}"
  def unique(name) when is_binary(name), do: "#{name}-#{System.unique_integer([:positive])}"

  @doc "Adds `entries` to the `:profiles` or `:stores` map until the test exits."
  @spec put(:profiles | :stores, map()) :: :ok
  def put(key, entries) when key in [:profiles, :stores] and is_map(entries) do
    update(key, &Map.merge(&1, entries))
    on_exit(fn -> update(key, &Map.drop(&1, Map.keys(entries))) end)
  end

  defp update(key, fun) do
    :global.trans({__MODULE__, self()}, fn ->
      current = Application.get_env(:jido_realm, key, %{})
      Application.put_env(:jido_realm, key, fun.(current))
    end)
  end
end
