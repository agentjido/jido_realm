# Exec

Declare the Realm with the `:program` Profile. The host supplies a runner
for each runtime and grants the agent access. After open, check that the
runtime appears in the effective capabilities.

## Run a file

Start a session with the following options. Bind it to `:work` as in
[First Realm](first-realm.md), with `:open`, `:close`, `:read`, `:write`,
and `:run` grants.

```elixir
alias Jido.Realm.{Placement, Runner, Session}

{:ok, session} =
  Session.start_link(
    provider: {Placement, :memory},
    runners: %{lua: {Runner.Lua, []}},
    max_run_ms: 2_000
  )
```

In a live action, open the Realm, save the entry point, and run it.

```elixir
alias Jido.Realm

{:ok, %{capabilities: capabilities}} = Realm.open(context, :work)
true = :lua in capabilities

{:ok, _} = Realm.file(context, :work, :create, "main.lua", ~S|print("Hello")|)

{:ok, %{status: :succeeded, output: output}} =
  Realm.exec(context, :work, {:entrypoint, :lua, "main.lua"}, timeout_ms: 1_000)
```

The result includes the run ID, status, exit code, combined output, and
published paths. Inspect the status even if the call returns `{:ok, result}`.
Use `args:` for literal arguments. Use `cwd:` for a working directory in
the Realm and `inputs:` to declare extra files for a runner that stages them.

Lua runs in a fresh VM and uses `realm.read` and `realm.write` for file
access. If evaluation succeeds, Realm publishes Lua drafts with revision
checks, one file at a time. Use `Jido.Realm.close/2` when work is complete.

## Run a named check

A named check lets the host select the check program and give the agent
permission to invoke it by name. This example uses a staged JavaScript
runner with a cached Node 22 image. Use an owned Local placement. Pass the
following `runners` and `commands` options to `Session.start_link/1`.

```elixir
adapter =
  {Jido.Realm.Runner.Docker,
   staged: [runtime: :javascript, image: "node:22-alpine", files: ["verify.ts"]]}

runners = %{javascript: adapter}
commands = %{
  verify: %{
    grant: :verify,
    schema: Jido.Joi.object(%{}),
    exec: {:check, :javascript, "verify.ts"},
    options: [timeout_ms: 15_000]
  }
}
```

Give the binding `:read`, `:run`, and `:verify` to run the check, and
`:write` to save its file. Open the Realm before you run these calls in an
action. The sample script confirms that the runner can start Node. For
your own project, make the check verify the behavior your service needs.

```elixir
alias Jido.Realm

{:ok, _} =
  Realm.file(context, :work, :create, "verify.ts", ~S|console.log("Check passed");|)

{:ok, %{status: :succeeded, id: check_id, source_ref: source_ref}} =
  Realm.exec(context, :work, {:command, :verify, %{}}, request_id: "verify-1")

{:ok, %{status: :succeeded}} = Realm.run_status(context, :work, check_id)
```

`Jido.Realm.commands/2` lists the commands and input schemas available to
the binding. To run a new check after a source edit, use a new request ID.
Within the same session, replaying the same request ID and request returns
the recorded result. A changed request with the same ID returns
`:request_conflict`. Use `mode: :background` only when the runner and
Profile supply background execution. Use `Jido.Realm.run_status/3` to read
progress or the final result.

Use `{:shell, :bash, command}` only if the host enables `coding: [bash: true]`
and supplies a runner with Bash command support. If a run returns
`{:error, {:unknown, id}}`, the host must confirm cleanup before the
session can release its placement.

## Require runtime controls

To require specific controls, declare them for the runtime in a custom
Profile. For example, this Profile requires JavaScript with read-only
inputs, private scratch space, loopback-only networking, and a non-root
user.

```elixir
%Jido.Realm.Profile{
  required: [:files, :javascript],
  execution_controls: %{
    javascript: [:read_only_inputs, :private_scratch, :loopback_only, :non_root]
  }
}
```

Open fails if the host binding cannot supply a JavaScript runner with
those controls. A Local file tree can supply the inputs to that runner.

A terminal result contains `id`, `runtime`, `status`, `exit_code`, combined
`output`, `truncated`, and `published`. A program that exits with a
nonzero status returns `:failed` with its diagnostics. An unconfirmed run
returns `{:error, {:unknown, id}}`. The session denies further work and
requires host recovery before it can release that lease.

Use `{Jido.Realm.Runner.Docker, image: image, context: context}` for Docker
runners. The host approves the image and Docker context. Each run executes
a fixed interpreter with literal arguments. Use images with the expected
interpreter path or set the host option `:binary`. See
[Program execution](../../test/integration/03_program_execution/README.md) for
the tested images, limits, and commands.

## Run programs in Docker Memory workspaces

Declare `realm :work, profile: :program` in the agent's `realms` block. The
host can bind it to one Memory session for all four runtimes.

```elixir
alias Jido.Realm.{Artifacts, Placement, Runner, Session}

{:ok, session} =
  Session.start_link(
    provider: {Placement, :memory},
    runners: %{
      lua: {Runner.Lua, []},
      bash: {Runner.Docker, image: "bash:5.2", workspace: :memory},
      python: {Runner.Docker, image: "python:3.13-alpine", workspace: :memory},
      javascript: {Runner.Docker, image: "node:22-alpine", workspace: :memory}
    }
  )

{:ok, store} = Artifacts.start_link(viewers: [:reviewer])

bindings = %{
  work: [session: session, presenter: {Artifacts, store},
         grants: [:open, :close, :read, :write, :run, :publish]]
}

# Pass [bindings: bindings] as the runtime options for Jido.Realm.Plugin.
```

The Docker Memory mode needs a trusted Docker context and a cached Linux
image with `/bin/sh`, `mkdir`, `base64` and `realpath`. It streams the
entry point and declared inputs into a fresh 16 MiB tmpfs at `/workspace`.
The input limit is 1 MiB per run. The program can read and write that tree.
Declare the UTF-8 output paths that Realm must save, up to 1 MiB of output
files per run. Interpret paths relative to the run's `cwd`. Create their
parent directories in Realm first. Include an existing file in both
`inputs` and `outputs` to update its contents.

Realm checks all returned files before it saves them. It checks the original
revision at each write. A failed write returns `:publication_failed` and
lists the paths that Realm already saved. A failed program saves no outputs.
Lua uses `realm.read` and `realm.write` inside the BEAM. An owned Memory
placement lasts until its session closes. The published bundles have their
own retention period in the presenter. Docker keeps its normal image and
container metadata on the engine.

Set `:private_network` on the Docker runner to select a host-approved
internal bridge network. Realm verifies the network and pins its ID. The
runner reports `:private_network` for that configuration and
`:loopback_only` for the default configuration.

## Run in the background and recover a lost reply

Use `mode: :background` with a runner that reports bounded progress.
`Jido.Realm.run_status/3` returns the current progress or terminal result.

```elixir
{:ok, %{id: id}} =
  Jido.Realm.exec(context, :work, {:entrypoint, :lua, "check.lua"}, mode: :background)

Jido.Realm.run_status(context, :work, id)
```

The host registers named commands with a schema and a grant in the
`:commands` option of `Jido.Realm.Session.start_link/1`.
`Jido.Realm.commands/2` lists commands for the caller's grants. A guest
command runs a host-configured script or entry point. A trusted host callback
receives the input and a reader limited to its approved paths. Its return
value is in the result's `:value` field.

Call `Jido.Realm.exec/4` with `:request_id` to recover a lost reply. Reuse the
same request and mode. A different request with the same ID returns
`:request_conflict`. A session retains explicit IDs and check results
until close, subject to the host's `:max_requests` limit (default 128).
On an `:unknown` result, the session owner can use
`Jido.Realm.Session.reconcile_run/2` where the runner can confirm cleanup.

## Coding actions and staged containers

Register the actions from `Jido.Realm.Coding.file_actions/0` for a Local or
Memory Realm. Use `read` to get a revision for `edit`. The same action can
read a group of files. `write` creates a file and returns its revision.
Use `glob` for file names and `grep` for matching lines.

For a staged Local workspace, select
`{Jido.Realm.Runner.Docker, staged: options}` or
`{Jido.Realm.Runner.AppleContainer, options}`. Set `:image` and the
`:files` or `:directories` to stage. Each guest gets a read-only snapshot
and private scratch space. The host can configure the runtime binary,
flags, environment, toolchain probe, and check exit codes. Set `grep: true`
to check for native ripgrep and make it available in the Bash guest.

Set the session option `coding: [bash: true]` to allow
`Realm.exec(context, :work, {:shell, :bash, "rg TODO lib"})` or the
`Jido.Realm.Coding.Bash` action. Grant `:read` and `:run` to that binding.
A host-approved check can use a Bash command or a program entry point.

```elixir
commands = %{
  verify: %{
    grant: :run,
    schema: Jido.Joi.object(%{}),
    exec: {:check, :bash, "mix test"}
  }
}

{:ok, %{status: :succeeded, id: check_id}} =
  Jido.Realm.exec(context, :work, {:command, :verify, %{}}, request_id: "check-1")
```

See the [Phoenix and LM Studio example](../../test/integration/09_model_driven_files/README.md)
for a host configuration that supplies the Mix dependencies offline.
The `invoke` and `coding_run` calls use the same execution path. The
deprecated `run/4,5` and `start_run/4,5` forms also do. Use `exec` with
`{:entrypoint, runtime, path}`, adding `mode: :background` in place of
`start_run`. `invoke` returns a host callback's result as
`{:ok, {:value, value}}`, so an `{:error, reason}` from `invoke` always comes
from Realm.
