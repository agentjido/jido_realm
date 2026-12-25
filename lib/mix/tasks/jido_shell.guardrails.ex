defmodule Mix.Tasks.JidoShell.Guardrails do
  @moduledoc """
  Enforces namespace and layout guardrails for Jido.Shell.

      mix jido_shell.guardrails [--root PATH]

  The task checks the project at `--root`, or the current directory, and
  fails with one line per violation.

  Extension rules implement `Mix.Tasks.JidoShell.Guardrails.Rule` and can be
  configured with:

      config :jido_realm, :guardrail_rules, [
        MyApp.CustomGuardrailRule
      ]
  """

  use Mix.Task

  @shortdoc "Validate Jido.Shell namespace/layout guardrails"

  @type violation ::
          {:collapsed_namespace_module,
           %{path: String.t(), line: pos_integer(), module: String.t()}}
          | {:legacy_layout_path, %{path: String.t()}}

  @default_rules [
    Mix.Tasks.JidoShell.Guardrails.Rules.CollapsedNamespace,
    Mix.Tasks.JidoShell.Guardrails.Rules.LegacyLayout
  ]

  @type option :: {:rules, [module()]}
  @type options :: [option()]

  @impl Mix.Task
  def run(args) do
    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [root: :string]
      )

    root = Keyword.get(opts, :root, File.cwd!())

    case check(root) do
      :ok ->
        Mix.shell().info("jido_shell guardrails: ok")
        :ok

      {:error, violations} ->
        Mix.raise(format_violations(violations))
    end
  end

  @doc """
  Runs the guardrail rules against `project_root`.

  Uses `configured_rules/0` unless the `:rules` option lists other modules.
  Returns `:ok` or `{:error, violations}` with the findings of every rule.
  Raises `ArgumentError` when a rule is not a module that defines `check/1`.
  """
  @spec check(String.t(), options()) :: :ok | {:error, [violation()]}
  def check(project_root \\ File.cwd!(), opts \\ [])
      when is_binary(project_root) and is_list(opts) do
    violations =
      opts
      |> rules()
      |> Enum.flat_map(&run_rule(&1, project_root))

    if violations == [], do: :ok, else: {:error, violations}
  end

  @doc "Returns the built-in namespace and layout rules."
  @spec default_rules() :: [module()]
  def default_rules, do: @default_rules

  @doc """
  Returns the built-in rules followed by the `:guardrail_rules` from the
  `:jido_realm` application environment, without duplicates.
  """
  @spec configured_rules() :: [module()]
  def configured_rules do
    @default_rules
    |> Kernel.++(configured_extension_rules())
    |> Enum.uniq()
  end

  @doc "Formats violations as a failure message with one line per violation."
  @spec format_violations([violation()]) :: String.t()
  def format_violations(violations) when is_list(violations) do
    header =
      "Jido.Shell guardrails failed: detected namespace/layout regressions that violate the package convention."

    details =
      Enum.map_join(violations, "\n", &format_violation/1)

    [header, details]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n")
  end

  defp rules(opts) do
    opts
    |> Keyword.get(:rules, configured_rules())
    |> normalize_rules!()
  end

  defp configured_extension_rules do
    :jido_realm
    |> Application.get_env(:guardrail_rules, [])
    |> List.wrap()
    |> normalize_rules!()
  end

  defp normalize_rules!(rules) when is_list(rules) do
    Enum.map(rules, fn rule ->
      if is_atom(rule) do
        rule
      else
        raise ArgumentError, "guardrail rule #{inspect(rule)} must be a module atom"
      end
    end)
  end

  defp run_rule(rule, project_root) do
    Code.ensure_loaded(rule)

    unless function_exported?(rule, :check, 1) do
      raise ArgumentError, "guardrail rule #{inspect(rule)} must define check/1"
    end

    case rule.check(project_root) do
      :ok -> []
      violations when is_list(violations) -> violations
    end
  end

  defp format_violation({:collapsed_namespace_module, %{path: path, line: line, module: module}}) do
    "- collapsed namespace module `#{module}` in `#{path}:#{line}` (expected dotted form like `Jido.Shell.*`)"
  end

  defp format_violation({:legacy_layout_path, %{path: path}}) do
    "- legacy layout path `#{path}` detected (expected `lib/jido_shell.ex` + `lib/jido_shell/**/*.ex`)"
  end
end
