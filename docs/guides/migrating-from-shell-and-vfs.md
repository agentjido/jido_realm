# Migrate from jido_shell and jido_vfs

`jido_realm` now contains `Jido.Shell` and `Jido.VFS`. Replace the standalone
packages with `jido_realm` alone. Module names, function signatures, error
structs and session event tuples stay the same, so most code needs no change.
[Shell changes](#shell-changes) lists the exceptions.
The standalone `jido_shell` and `jido_vfs` repositories are in maintenance mode
and accept only critical fixes.

## Replace the dependencies

Remove every `:jido_shell`, `:jido_vfs` and `:jido_workspace` entry, any
`override: true` on them, and any `JIDO_SHELL_PATH` or `JIDO_VFS_PATH` switch.
Then add Realm:

```elixir
def deps do
  [
    # Hex
    {:jido_realm, "~> 0.1"}
    # or Git
    # {:jido_realm, github: "agentjido/jido_realm", ref: "<commit>"}
  ]
end
```

If you use the `Jido.VFS` S3 adapter, also add the optional
`{:ex_aws, "~> 2.8"}`, `{:ex_aws_s3, "~> 2.6"}` and `{:sweet_xml, "~> 0.6"}`.
The standalone `jido_vfs` package required them; Realm does not.

Run `mix deps.unlock jido_shell jido_vfs jido_workspace` and `mix deps.get`.

A standalone copy left in the dependency tree defines the same modules a
second time, and Mix reports duplicate modules or picks one silently. Before
you install Realm, check that no other dependency still brings one in:

```sh
mix deps.tree | grep -E "jido_(shell|vfs|workspace)"
```

The command prints nothing once the tree is clean. `jido_workspace` was the
former name of Realm and depends on both packages, so remove it too. After the
switch, `mix jido_realm.doctor --lane core` reports `jido_vfs` and `jido_shell`
as attention items if either application is still present.

## Move the configuration to `:jido_realm`

| Before | After |
| --- | --- |
| `config :jido_vfs, :github, access_token: ...` | `config :jido_realm, :github, access_token: ...` |
| `config :jido_shell, :guardrail_rules, [MyRule]` | `config :jido_realm, :guardrail_rules, [MyRule]` |

Keys and values are unchanged. Realm no longer reads the `:jido_vfs` or
`:jido_shell` application environment.

## Start one application

The `:jido_realm` application starts the VFS registry, the Shell mount table,
session registry and supervisors, and the Realm controllers. Remove
`:jido_shell` and `:jido_vfs` from `extra_applications`, `included_applications`
and any `Application.ensure_all_started/1` call. `Jido.VFS.Application` and
`Jido.Shell.Application` no longer exist, and the Shell registries and
supervisors run under `Jido.Realm.Supervisor` instead of `Jido.Shell.Supervisor`.

`Jido.Shell.version/0` now returns the `jido_realm` version.

## Tasks

`mix jido_shell` and `mix jido_shell.guardrails` keep their names. Use
`mix igniter.install jido_realm` instead of the `jido_shell.install` and
`jido_vfs.install` installers.

## Shell changes

- `Jido.Shell.Agent.stop/1` returns
  `{:error, %Jido.Shell.Error{code: {:session, :not_found}}}` for an unknown
  session instead of `{:error, :not_found}`, like the other Agent calls.
- Custom `Jido.Shell.Backend` modules receive limits as one
  `Jido.Shell.Limits` struct in the `:limits` execution option. The `:timeout`
  and `:output_limit` options are gone; read `limits.max_runtime_ms` and
  `limits.max_output_bytes` instead. Callers still set limits in
  `execution_context`.
- Backends no longer receive `:session_state`. Use the `session_id`,
  `workspace_id`, `cwd`, `env` and `meta` that `init/1` receives, and the
  `:dir`, `:env` and `:execution_context` of each command.
- `Jido.Shell.Guardrails` moved into the Mix task as
  `Mix.Tasks.JidoShell.Guardrails`, and `Jido.Shell.Guardrails.Rule` is now
  `Mix.Tasks.JidoShell.Guardrails.Rule`. The task name and the
  `:guardrail_rules` configuration are unchanged.
- The `bash` command runs scripts in the Bash backend's interpreter, and
  `Jido.Shell.Sandbox.Bash` is gone. Scripts get real Bash semantics, so a
  failing command no longer stops the script; the last command's exit status
  decides the result, and an unregistered command such as `uname` fails with
  `{:command, :exit_code}` instead of `{:shell, :unknown_command}`. Variables a
  script sets no longer reach the session; its final working directory still
  does. Network commands are checked against `execution_context.network` on
  this path and in the Bash backend, which used to ignore it.

## Direct use stays independent

A file-only caller needs neither an agent nor a Shell session:

```elixir
filesystem = Jido.VFS.Adapter.Local.configure(prefix: "/srv/data")
:ok = Jido.VFS.write(filesystem, "note.txt", "hello")
{:ok, "hello"} = Jido.VFS.read(filesystem, "note.txt")
```

Shell sessions borrow the storage their owner provides. Closing a session
leaves a host-owned store intact:

```elixir
filesystem = Jido.VFS.Adapter.InMemory.configure(name: :shared)
{:ok, _store} = Jido.VFS.Adapter.InMemory.start_link(filesystem)

{:ok, session} = Jido.Shell.Agent.new(filesystem)
{:ok, _} = Jido.Shell.Agent.run(session, "write /note.txt hello")
:ok = Jido.Shell.Agent.stop(session)

{:ok, "hello"} = Jido.VFS.read(filesystem, "note.txt")
```

See the [Jido.VFS guide](vfs/README.md) and the [Jido.Shell guide](shell/README.md)
for the full APIs.
