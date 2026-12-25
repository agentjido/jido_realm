defmodule Jido.Shell.Limits do
  @moduledoc """
  Runtime and output limits for one command.

  Callers set limits in `execution_context`, either under `:limits` or at the
  top level:

      execution_context: %{limits: %{max_runtime_ms: 5_000, max_output_bytes: 50_000}}

  `ShellSessionServer` reads them once with `from_context/1` and passes the
  struct to backends as the `:limits` execution option. A `nil` field means
  no limit.
  """

  defstruct max_runtime_ms: nil, max_output_bytes: nil

  @type t :: %__MODULE__{
          max_runtime_ms: pos_integer() | nil,
          max_output_bytes: pos_integer() | nil
        }

  @doc """
  Reads limits from an execution context map or keyword list.

  Keys may be atoms or strings, and values may be positive integers or
  strings that parse to one. Values under `:limits` take precedence over
  top-level values. Anything else is ignored.

  ## Examples

      iex> Jido.Shell.Limits.from_context(%{limits: %{max_runtime_ms: 100}, max_output_bytes: "64"})
      %Jido.Shell.Limits{max_runtime_ms: 100, max_output_bytes: 64}

      iex> Jido.Shell.Limits.from_context(%{"limits" => %{"max_runtime_ms" => 0}})
      %Jido.Shell.Limits{max_runtime_ms: nil, max_output_bytes: nil}
  """
  @spec from_context(map() | keyword()) :: t()
  def from_context(execution_context) do
    limits = get_opt(execution_context, :limits, %{})

    %__MODULE__{
      max_runtime_ms: limit(limits, execution_context, :max_runtime_ms),
      max_output_bytes: limit(limits, execution_context, :max_output_bytes)
    }
  end

  defp limit(limits, execution_context, key) do
    parse(get_opt(limits, key, get_opt(execution_context, key, nil)))
  end

  defp parse(value) when is_integer(value) and value > 0, do: value

  defp parse(value) when is_binary(value) do
    case Integer.parse(value) do
      {parsed, ""} when parsed > 0 -> parsed
      _ -> nil
    end
  end

  defp parse(_), do: nil

  defp get_opt(source, key, default) when is_map(source) do
    case Map.fetch(source, key) do
      {:ok, value} -> value
      :error -> Map.get(source, Atom.to_string(key), default)
    end
  end

  defp get_opt(source, key, default) when is_list(source) do
    if Keyword.keyword?(source), do: Keyword.get(source, key, default), else: default
  end

  defp get_opt(_source, _key, default), do: default
end
