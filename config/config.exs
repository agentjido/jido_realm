import Config

# Default workspace configuration
config :jido_realm,
  default_adapter: Jido.VFS.Adapter.InMemory

# git_hooks installs into `git rev-parse --git-path hooks`. When core.hooksPath
# is set, that directory is shared with other repositories, so skip the install.
shared_git_hooks? =
  System.find_executable("git") != nil and
    match?({_, 0}, System.cmd("git", ["config", "core.hooksPath"], stderr_to_stdout: true))

config :git_hooks, auto_install: not shared_git_hooks?

if config_env() == :dev do
  config :git_hooks,
    verbose: true,
    hooks: [
      commit_msg: [
        tasks: [
          {:cmd, "mix git_ops.check_message", include_hook_args: true}
        ]
      ]
    ]

  config :git_ops,
    mix_project: Jido.Realm.MixProject,
    changelog_file: "CHANGELOG.md",
    repository_url: "https://github.com/agentjido/jido_realm",
    manage_mix_version?: true,
    version_tag_prefix: "v",
    types: [
      feat: [header: "Features"],
      fix: [header: "Bug Fixes"],
      perf: [header: "Performance"],
      refactor: [header: "Refactoring"],
      docs: [hidden?: true],
      test: [hidden?: true],
      chore: [hidden?: true],
      ci: [hidden?: true]
    ]
end

# Import environment specific config
if config_env() in [:dev, :test] do
  import_config "#{config_env()}.exs"
end
