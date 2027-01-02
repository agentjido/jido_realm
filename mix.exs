defmodule Jido.Realm.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/agentjido/jido_realm"
  @description "Working files, execution environments, and previews for Jido agents"

  def project do
    [
      app: :jido_realm,
      version: @version,
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),
      test_ignore_filters: [&integration_fixture?/1],

      # Documentation
      name: "Jido.Realm",
      description: @description,
      source_url: @source_url,
      homepage_url: @source_url,
      package: package(),
      docs: docs(),

      # Test Coverage
      test_coverage: [
        tool: ExCoveralls,
        summary: [threshold: 90]
      ],

      # Dialyzer
      dialyzer: [
        plt_add_apps: [:mix]
      ]
    ]
  end

  def cli do
    [
      preferred_envs: [
        "test.examples": :test,
        "test.realm": :test,
        "test.coverage": :test,
        coveralls: :test,
        "coveralls.github": :test,
        "coveralls.html": :test,
        "coveralls.json": :test
      ]
    ]
  end

  def application do
    [
      extra_applications: [:logger, :crypto, :sasl, :ssh, :public_key, :inets, :ssl],
      mod: {Jido.Realm.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp integration_fixture?(path) do
    Path.basename(path) in [
      "apple_edit_guest.exs",
      "apple_edit_tools.exs",
      "sprite_app_fixture.exs"
    ]
  end

  # Plumbline requires Elixir 1.20. Keep the dependency in the lock on older versions.
  defp plumbline_envs do
    if Version.match?(System.version(), "~> 1.20"), do: [:dev, :test], else: []
  end

  defp deps do
    [
      # Runtime
      # Drop the override once a jido release accepts zoi ~> 0.20.1 (agentjido/jido#777).
      {:zoi, "~> 0.20.1", override: true},
      {:splode, "~> 0.3.0"},
      {:jason, "~> 1.4"},
      {:telemetry, "~> 1.0"},
      {:uniq, "~> 0.6"},
      {:eternal, "~> 1.2.2"},
      {:req, "~> 0.6"},
      # Optional: the Jido.VFS S3 adapter.
      {:ex_aws, "~> 2.8", optional: true},
      {:ex_aws_s3, "~> 2.6", optional: true},
      {:sweet_xml, "~> 0.6", optional: true},
      # Jido.Shell Bash backend.
      {:bash, "~> 0.6.0"},
      # Build the locked exec-port against the host libc. The default download
      # uses the latest release and can require a newer glibc than the runner.
      {:erlexec, "~> 2.7.0", system_env: [{"REBUILD_ERLEXEC", "1"}]},
      {:lua, "~> 1.1.0"},
      {:jido, "~> 3.0.0-beta.3"},
      {:sprites, "~> 0.3.0"},
      # Sprites 0.2.4 caps Cowlib at 2.19. Keep the override for security fixes.
      {:cowlib, "~> 2.24.0", override: true},

      # Dev/Test
      {:plumbline, "1.0.0-rc.3", only: plumbline_envs(), runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.31", only: :dev, runtime: false},
      {:doctor, "~> 0.21", only: [:dev, :test], runtime: false},
      {:excoveralls, "~> 0.18", only: [:dev, :test]},
      {:git_hooks, "~> 0.8", only: [:dev, :test], runtime: false},
      {:git_ops, "~> 2.9", only: :dev, runtime: false},
      {:mimic, "~> 2.0", only: :test},
      {:stream_data, "~> 1.0", only: [:dev, :test]},
      {:minio_server, "~> 0.4.0", only: [:dev, :test]},

      # Installer
      {:igniter, "~> 0.7", optional: true}
    ]
  end

  defp aliases do
    [
      setup: ["deps.get", &install_git_hooks/1],
      "test.examples": &examples/1,
      "test.realm": &realm_examples/1,
      "test.integration": &integration/1,
      "test.coverage": &coverage/1,
      q: ["quality"],
      quality: [
        "format --check-formatted",
        "jido_shell.guardrails",
        "compile --warnings-as-errors",
        "credo --strict",
        "dialyzer",
        "doctor --raise"
      ]
    ]
  end

  # config/config.exs turns off auto_install when core.hooksPath is set.
  defp install_git_hooks(_) do
    if Application.get_env(:git_hooks, :auto_install) do
      Mix.Task.run("git_hooks.install")
    else
      Mix.shell().info(
        "Skipping git hooks: core.hooksPath is set and is shared with other repositories."
      )
    end
  end

  defp package do
    [
      files: [
        ".formatter.exs",
        "CHANGELOG.md",
        "CONTRIBUTING.md",
        "LICENSE",
        "README.md",
        "HOST.md",
        "VISION.md",
        "config",
        "lib",
        "src",
        "API_SPEC.md",
        "SANDBOX.md",
        "DEPLOY.md",
        "docs/guides",
        "docs/source-imports.md",
        "docs/workspace-asset-lifecycle.md",
        "mix.exs",
        "usage-rules.md",
        "usage-rules"
      ],
      maintainers: ["Agent Jido Team"],
      licenses: ["Apache-2.0"],
      links: %{
        "Changelog" => "https://hexdocs.pm/jido_realm/changelog.html",
        "Discord" => "https://jido.run/discord",
        "Documentation" => "https://hexdocs.pm/jido_realm",
        "GitHub" => @source_url,
        "Website" => "https://jido.run"
      }
    ]
  end

  defp docs do
    guide_groups = [
      "Start here": [
        {"docs/guides/table_of_contents.md", filename: "guides"},
        {"README.md", title: "Jido Realm"},
        {"HOST.md", title: "Realm host API"},
        {"docs/guides/first-realm.md", title: "First Realm"},
        {"docs/guides/files.md", title: "Realm files"},
        {"docs/guides/exec.md", title: "Realm execution"},
        {"docs/guides/services.md", title: "Realm services"},
        {"docs/guides/artifacts.md", title: "Realm artifacts"},
        {"docs/guides/providers.md", title: "Realm providers"}
      ],
      "Shell and VFS": [
        {"docs/guides/vfs/README.md", title: "Jido.VFS", filename: "vfs"},
        {"docs/guides/vfs/jido-agent-integration.md", title: "VFS in Jido agents"},
        {"docs/guides/vfs/adapter-onboarding-checklist.md", title: "VFS adapter checklist"},
        {"docs/guides/shell/README.md", title: "Jido.Shell", filename: "shell"},
        {"docs/guides/shell/MIGRATION.md",
         title: "Shell API migration", filename: "shell-migration"},
        {"docs/guides/shell/GUARDRAILS.md", title: "Shell guardrails"},
        {"docs/guides/migrating-from-shell-and-vfs.md",
         title: "Migrate from jido_shell and jido_vfs"}
      ],
      "Execution and delivery": [
        {"SANDBOX.md", title: "Run in a sandbox"},
        {"DEPLOY.md", title: "Deploy a saved result"}
      ],
      Maintenance: [
        {"CONTRIBUTING.md", title: "Contributing"},
        {"docs/source-imports.md", title: "Imported source"},
        {"CHANGELOG.md", title: "Change log"},
        {"LICENSE", title: "License"}
      ],
      "Earlier designs": [
        {"API_SPEC.md", title: "Realm host API proposal"},
        {"docs/workspace-asset-lifecycle.md", title: "Realm asset lifecycle proposal"}
      ]
    ]

    [
      main: "guides",
      source_ref: "v#{@version}",
      extra_section: "Guides",
      groups_for_modules: [
        Realm: [
          Jido.Realm,
          Jido.Realm.Plugin,
          Jido.Realm.Profile,
          Jido.Realm.Session,
          Jido.Realm.Artifacts,
          Jido.Realm.Preview
        ],
        "Realm placements": [
          Jido.Realm.Provider,
          Jido.Realm.Placement,
          Jido.Realm.Memory,
          Jido.Realm.RemoteFiles,
          Jido.Realm.Provider.SharedCheckout,
          Jido.Realm.Provider.Sprite,
          Jido.Realm.Provider.VFS
        ],
        "Realm runners": ~r/^Jido\.Realm\.Runner(\.|$)/,
        "Coding actions": ~r/^Jido\.Realm\.Coding(\.|$)/,
        "Mix tasks": [
          Mix.Tasks.JidoRealm.Doctor,
          Mix.Tasks.JidoRealm.Install,
          Mix.Tasks.JidoShell,
          Mix.Tasks.JidoShell.Guardrails,
          Mix.Tasks.JidoShell.Guardrails.Rule
        ],
        Host: [
          Jido.Realm.Host,
          Jido.Realm.Host.Handle,
          Jido.Realm.Host.Entry,
          Jido.Realm.Host.Error,
          Jido.Realm.Host.Execution,
          Jido.Realm.Host.FileView,
          Jido.Realm.Host.Info
        ],
        "Durable references": [
          Jido.Realm.Host.Snapshot,
          Jido.Realm.Host.InfrastructureRef,
          Jido.Realm.Host.CommandRef
        ],
        "Profiles and providers": [
          Jido.Realm.Host.Profile,
          Jido.Realm.Host.Policy,
          Jido.Realm.Host.Provider,
          Jido.Realm.Host.Schemas
        ],
        Sandboxes: ~r/^Jido\.Realm\.Host\.Sandbox(\.|$)/,
        Deployment: ~r/^Jido\.Realm\.Host\.Deploy(\.|$)/,
        VFS: ~r/^Jido\.VFS(\.|$)/,
        Shell: ~r/^Jido\.Shell(\.|$)/
      ],
      nest_modules_by_prefix: [
        Jido.Realm.Host.Sandbox,
        Jido.Realm.Host.Deploy,
        Jido.VFS,
        Jido.Shell
      ],
      extras: Enum.flat_map(guide_groups, &elem(&1, 1)),
      groups_for_extras:
        for {group, guides} <- guide_groups do
          {group, Enum.map(guides, &elem(&1, 0))}
        end
    ]
  end

  defp examples(args) do
    Mix.Task.run(
      "test",
      numbered_example_files() ++ ["--include", "integration" | args]
    )
  end

  defp realm_examples(args) do
    files =
      Enum.flat_map(
        ["examples/realm", "test/integration"],
        &Path.wildcard(&1 <> "/**/*_test.exs")
      )

    Mix.Task.run("test", files ++ args)
  end

  defp integration(args) do
    for file <- integration_example_files() do
      {_, status} =
        System.cmd("mix", ["test", file, "--include", "integration"] ++ args,
          into: IO.stream(),
          env: [{"MIX_ENV", "test"}]
        )

      if status != 0, do: Mix.raise("Integration example failed: #{file}")
    end
  end

  defp coverage(args) do
    output = "cover/examples"
    File.rm_rf!(output)
    File.mkdir_p!(output)

    examples = integration_example_files()

    for {file, index} <- Enum.with_index(examples) do
      coverage_run(
        [
          "coveralls.json",
          file,
          "--include",
          "integration",
          "--export-coverage",
          "examples/#{index}"
        ] ++
          args
      )
    end

    # The examples already ran in isolation. --include integration would also
    # opt into the live Sprite suite on machines with a token.
    tests =
      Path.wildcard("test/**/*_test.exs") --
        ["test/jido_vfs/adapter/sprite_integration_test.exs" | examples]

    realm = Path.wildcard("examples/realm/{01,02,03,11}_*/example_test.exs")
    docker = if System.get_env("JIDO_SANDBOX_DOCKER") == "1", do: ~w(--include docker), else: []

    selection =
      ["--import-cover", output, "--include", "integration"] ++ docker ++ tests ++ realm ++ args

    coverage_run(["coveralls.json" | selection])
    coverage_run(["coveralls" | selection])
  end

  defp coverage_run(args) do
    {_, status} =
      System.cmd("mix", args,
        into: IO.stream(),
        env: [{"MIX_ENV", "test"}, {"JIDO_COVERAGE_DIR", Path.expand("cover/examples")}]
      )

    if status != 0, do: Mix.raise("Coverage test run failed")
  end

  defp integration_example_files do
    numbered_example_files() ++ Path.wildcard("test/examples/**/*_test.exs")
  end

  defp numbered_example_files, do: Path.wildcard("examples/[0-9][0-9]_*/**/*_test.exs")
end
