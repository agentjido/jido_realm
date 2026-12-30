defmodule Jido.Shell.Command.Registry do
  @moduledoc """
  Registry for looking up command modules by name.
  """

  # The Bash prelude needs these names at compile time, before the commands
  # that use the interpreter are available. Resolve only this fixed list of
  # builtins to modules, never a name supplied by a caller.
  @commands Map.new(~w(echo pwd ls cat cd mkdir write bash sleep seq help env rm cp), fn name ->
              {name, Module.concat(Jido.Shell.Command, Macro.camelize(name))}
            end)

  @doc """
  Looks up a command module by name.

  Returns `{:ok, module}` or `{:error, :not_found}`.
  """
  @spec lookup(String.t()) :: {:ok, module()} | {:error, :not_found}
  def lookup(name) do
    case commands()[name] do
      nil -> {:error, :not_found}
      module -> {:ok, module}
    end
  end

  @doc """
  Returns a list of all available command names.
  """
  @spec list() :: [String.t()]
  def list do
    Map.keys(commands())
  end

  @doc """
  Returns the full command registry map.
  """
  @spec commands() :: %{String.t() => module()}
  def commands, do: @commands
end
