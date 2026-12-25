defmodule Mix.Tasks.JidoShell.Guardrails.Rule do
  @moduledoc """
  Behaviour for `mix jido_shell.guardrails` rules.
  """

  alias Mix.Tasks.JidoShell.Guardrails

  @callback check(project_root :: String.t()) :: :ok | [Guardrails.violation()]
end
