# Jido Realm

[![CI](https://github.com/agentjido/jido_realm/actions/workflows/ci.yml/badge.svg)](https://github.com/agentjido/jido_realm/actions/workflows/ci.yml)
[![License](https://img.shields.io/github/license/agentjido/jido_realm.svg)](https://github.com/agentjido/jido_realm/blob/main/LICENSE)
[![Ecosystem](https://img.shields.io/badge/ecosystem-jido.run-0ea5e9.svg)](https://jido.run/ecosystem)
[![Discord](https://img.shields.io/badge/discord-join-5865F2.svg?logo=discord&logoColor=white)](https://jido.run/discord)

Jido Realm is an Elixir library for developers whose agents edit files and run
programs. Your application decides where an agent works, such as a directory,
an in-memory store or a container, and which operations it may perform. The
agent then gets a bounded workspace instead of your machine's file system and
shell.

Jido Realm extends Jido agents and requires Jido 3.0.0-beta.3, which it
installs for you. [Guides](https://github.com/agentjido/jido_realm/blob/main/docs/guides/table_of_contents.md) · [Jido ecosystem](https://jido.run/ecosystem)

> **Status:** Not yet published on Hex. Install it from GitHub pinned to a
> commit. It is pre-1.0 and built on the Jido 3.0 beta, so APIs can change at
> any commit: evaluate it, but don't depend on it in production yet. See
> [Versions and support](#versions-and-support).

## Why Jido Realm?

An agent that calls `File` and `System.cmd` directly runs with your
application's full rights: any path, any program, the network, and no record
of what it may touch. Jido Realm puts a boundary the host controls between the
agent and the machine, and keeps the agent's code the same when you move it.

- **One interface for every place to work.** The same `realm.*` Signals edit a
  local directory or an in-memory store. See the [Quick start](#quick-start)
  and [Run a Lua program in a Memory Realm](#run-a-lua-program-in-a-memory-realm).
- **Access the host grants, per Realm.** Paths stay inside the Realm, and each
  binding lists its operations. See [Combine two Realms in your own Action](#combine-two-realms-in-your-own-action).
- **Programs in isolation.** Lua runs in a fresh VM inside the BEAM; Python,
  Bash and JavaScript run in Docker with networking off. See
  [Run Python in a Docker container](#run-python-in-a-docker-container).
- **Results a reviewer can open.** An HTML page outlives the Realm. See
  [Publish an HTML page for a reviewer](#publish-an-html-page-for-a-reviewer).
- **Work that survives a restart.** Save a tree from host code and reopen it in
  a new BEAM. See [Save a working tree and reopen it](#save-a-working-tree-and-reopen-it).

## Requirements

- Elixir 1.18 or later.
- A C++ compiler and `make` to build the `erlexec` port program, for example
  `build-essential` on Debian or the Xcode command line tools on macOS.
- Docker, only for container runners. Realm never pulls images; pull them first.

## Installation

Jido Realm is not on Hex yet. Add it to `deps/0` in `mix.exs`, pinned to the
commit this README was tested against:

```elixir
def deps do
  [
    {:jido_realm,
     github: "agentjido/jido_realm", ref: "b540c0bb183e9998534c68254a1b0d630a9afdd6"}
  ]
end
```

Run `mix deps.get`. Realm starts its own OTP application. It contains
`Jido.Shell` and `Jido.VFS`, so don't also add `jido_shell`, `jido_vfs` or
`jido_workspace`; see the
[migration guide](https://github.com/agentjido/jido_realm/blob/main/docs/guides/migrating-from-shell-and-vfs.md).

## Quick start

This script gives an agent one Realm backed by a local directory, creates a
file through it, and tries to create the same file again. It needs no external
service. Save it as `quickstart.exs` in your project and run
`mix run quickstart.exs`. It writes `realm-demo/notes.txt` in the current
directory; delete `realm-demo` before running it again.

```elixir
defmodule MyFileAgent do
  use Jido.Agent, name: "my_file_agent", plugins: [Jido.Realm.Plugin]

  realms do
    realm :work, profile: :files
  end
end

root = Path.expand("realm-demo")
File.mkdir_p!(root)

{:ok, _} = Jido.start(name: QuickStart.Jido)

{:ok, server} =
  Jido.start_agent(QuickStart.Jido, MyFileAgent,
    id: "files",
    plugin_runtime_options: [{Jido.Realm.Plugin, bindings: %{work: [root: root]}}]
  )

:ok = Jido.AgentServer.await_ready(server)

create =
  Jido.Signal.new!("realm.file.create", %{realm: :work, path: "notes.txt", content: "Hello"},
    source: "/demo"
  )

{:ok, %{status: :committed, reply: reply}} = Jido.AgentServer.call(server, create)
IO.inspect({reply.type, reply.data})
#=> {"realm.file.result", %{path: "notes.txt", operation: :create}}

IO.inspect(File.read!(Path.join(root, "notes.txt")))
#=> "Hello"

{:ok, %{status: :failed, error: error}} = Jido.AgentServer.call(server, create)
IO.inspect({error.details.code, error.details.reason})
#=> {:realm_file_error, :already_exists}
```

The host bound `:work` to a directory when it started the agent, and the agent
only named the Realm. A failed file operation fails that Jido turn with
`:realm_file_error` and a `reason`, and the agent keeps running.

## How an agent reaches its files

An agent declares the Realms it needs. The host decides what backs each one
and what the agent may do there. A request takes this path:

```text
realm.* Signal, or Jido.Realm call in an Action
  -> the agent's Realm declaration (name and Profile)
  -> the host's binding for that Realm (grants checked here)
  -> a directory, a store, or a managed session
  -> the session's provider and runners (Memory, Local, VFS, Sprite, Docker, Lua)
  -> reply Signal, or a failed turn with a reason
```

The pieces:

- **Realm**: a named place to work, declared in the agent's `realms` block
  with `realm :work, profile: :files`.
- **Profile**: the capabilities the agent needs. `:files` asks for file
  operations, `:program` adds runtimes and services, and a module that
  implements `c:Jido.Realm.Profile.requirements/0` can require a specific
  runtime or isolation control.
- **Binding**: what the host passes for each Realm in `plugin_runtime_options`
  when it starts the agent. Use `root:` for a directory, `backend:` for a
  store such as `{Jido.Realm.Memory, store}`, or `session:` for a managed
  session. Add `grants:` to list allowed operations.
- **Session and provider**: a managed session owns a placement and its
  runners. `realm.open` returns the capabilities the Profile asks for, the host
  permits, and the provider can supply. With `owner: pid`, the session closes
  when that process exits.
- **Grants**: the operations a binding allows, such as `:read`, `:write`,
  `:run` and `:publish`. Managed sessions also use `:open` and `:close`, and
  services use `:service` and `:expose`.

Agents use these Signals, each with `realm` in its data, or the matching
`Jido.Realm` functions (`open/2`, `file/5`, `exec/4`, `copy/3`,
`publish_artifact/4`, `close/2`) from an Action's `context`:

| Signals | Data | Reply |
| --- | --- | --- |
| `realm.open`, `realm.close` | None | `realm.opened` with `capabilities`, `realm.closed` |
| `realm.file.create`, `realm.file.edit` | `path`, `content` | `realm.file.result` |
| `realm.file.read`, `realm.file.delete` | `path` | `realm.file.result`; a read adds `content` |
| `realm.file.mkdir`, `list`, `rename`, `search`, and the `*_revision` forms | See the [Files guide](https://github.com/agentjido/jido_realm/blob/main/docs/guides/files.md) | `realm.file.result` |
| `realm.program.run` | `runtime`, `entrypoint`, optional `cwd`, `args`, `inputs`, `outputs`, `timeout_ms` | `realm.program.result` |
| `realm.artifact.publish` | `entrypoint`, `paths` | `realm.artifact.published` |

Paths are relative to the Realm root, and text is UTF-8. Realm rejects empty
path components, `.`, `..`, and names that start with `.jido-realm-`; the Local
backend also rejects symlinks. A file change happens inside the Jido Action,
so it stays in place if a later step in the same turn fails.

Your application owns the bindings, sessions, grants, images and any gateway
that serves previews. Realm owns path checks, grant checks, capability
admission, runner limits and cleanup on close. Trusted host code that needs no
agent uses `Jido.Realm.Host` instead; see
[Save a working tree and reopen it](#save-a-working-tree-and-reopen-it).

## Providers, runtimes and host prerequisites

Pick a placement for files, then add runners for programs. The
[Providers guide](https://github.com/agentjido/jido_realm/blob/main/docs/guides/providers.md)
has the options for each.

| Placement | How to bind it | Files | On close |
| --- | --- | --- | --- |
| Local directory | `root: dir`, or session provider `{Jido.Realm.Placement, {:local, root}}` | Text, tree, revisions, search, streams | An owned directory is deleted |
| Memory | `backend: {Jido.Realm.Memory, store}`, or `{Jido.Realm.Placement, :memory}` | Text, tree, revisions, search, streams | An owned store is stopped |
| VFS store | `{Jido.Realm.Provider.VFS, filesystem}` | Create, read, edit, delete | The host's store is kept |
| Fly.io Sprite | `{Jido.Realm.Provider.Sprite, options}` | Reads approved UTF-8 files | A borrowed Sprite is kept; an owned one is deleted |
| Shared Docker checkout | `{Jido.Realm.Provider.SharedCheckout, options}` | Text, tree, revisions on the command mount | The host checkout is kept |

| Runtime | Runner | What the program can see | Needs |
| --- | --- | --- | --- |
| Lua | `Jido.Realm.Runner.Lua` | Reads and writes through `realm.read` and `realm.write`; writes are saved with revision checks after a successful run | Nothing beyond Realm |
| Bash, Python, JavaScript | `Jido.Realm.Runner.Docker` | The entry point and declared inputs, read-only or in a private tmpfs; only declared outputs are saved; networking off by default | Docker and a cached image |
| Bash, Python, JavaScript | `Jido.Realm.Runner.AppleContainer` | A read-only snapshot of a staged Local workspace and private scratch space | The `container` CLI on Apple silicon and a cached arm64 image |
| Native services | `preview: {:native, ...}` | Host-approved executable with the host user's rights | A C++ toolchain and a non-root host |

Run times default to 2 seconds per program, up to 20 seconds, and a session
caps them with `:max_run_ms`. The default test suite covers Sprites through a
controlled transport; the live Sprite test needs a dedicated Sprites account.
[Exec guide](https://github.com/agentjido/jido_realm/blob/main/docs/guides/exec.md) ·
[Services guide](https://github.com/agentjido/jido_realm/blob/main/docs/guides/services.md)

### Check host and test prerequisites

After `mix deps.get`, run the doctor from your project root to see which
runtimes this machine can supply:

```sh
mix jido_realm.doctor --lane docker --strict
```

It reports each lane as `ready` or `attention`, with a line per check such as
`python_image | ok` or `bash_image | missing`, and `--strict` exits nonzero
when a selected lane needs attention. The lanes are `core`, `native`,
`docker`, `browser`, `apple_container`, `sprites`, `live_sprite` and
`lmstudio`; without `--lane` it checks them all, and `--format json` prints
the report as JSON. The doctor checks local prerequisites only. It doesn't
sign in to Sprites or check which model LM Studio has loaded.

## Examples

Each example runs against the pinned commit with no API key. They share a
small helper that starts an agent with bindings and sends it Signals. Save it
as `lib/realm_examples.ex`, then run each script with `mix run <file>`.

```elixir
defmodule RealmExamples do
  def start(agent_module, bindings) do
    instance = Module.concat(agent_module, Jido)
    {:ok, _} = Jido.start(name: instance)

    {:ok, agent} =
      Jido.start_agent(instance, agent_module,
        id: "example",
        plugin_runtime_options: [{Jido.Realm.Plugin, bindings: bindings}]
      )

    :ok = Jido.AgentServer.await_ready(agent)
    agent
  end

  def call(agent, type, data) do
    signal = Jido.Signal.new!(type, data, source: "/examples")
    {:ok, result} = Jido.AgentServer.call(agent, signal, timeout: 30_000)
    result
  end
end
```

### Run a Lua program in a Memory Realm

A managed session gives the agent an in-memory file tree and a Lua runner. The
agent opens the Realm, saves a program, and runs it. Close removes the store
and its files. Nothing is written to disk. Save it as `lua.exs`.

```elixir
defmodule Notes.Agent do
  use Jido.Agent, name: "notes_agent", plugins: [Jido.Realm.Plugin]

  realms do
    realm :work, profile: :program
  end
end

{:ok, session} =
  Jido.Realm.Session.start_link(
    provider: {Jido.Realm.Placement, :memory},
    runners: %{lua: {Jido.Realm.Runner.Lua, []}}
  )

grants = [:open, :close, :read, :write, :run]
agent = RealmExamples.start(Notes.Agent, %{work: [session: session, grants: grants]})
call = fn type, data -> RealmExamples.call(agent, type, Map.put(data, :realm, :work)) end

%{reply: %{data: %{capabilities: capabilities}}} = call.("realm.open", %{})
IO.inspect(:lua in capabilities)
#=> true

call.("realm.file.create", %{path: "notes.txt", content: "buy milk\nship docs\n"})

call.("realm.file.create", %{path: "count.lua", content: ~S"""
local _, lines = string.gsub(realm.read("notes.txt"), "\n", "")
realm.write("summary.txt", lines .. " notes")
print("counted " .. lines)
"""})

%{reply: %{data: run}} = call.("realm.program.run", %{runtime: "lua", entrypoint: "count.lua"})
IO.inspect({run.status, run.output, run.published})
#=> {:succeeded, "counted 2\n", ["summary.txt"]}

%{status: :failed, error: error} = call.("realm.file.read", %{path: "../notes.txt"})
IO.inspect(error.details.reason)
#=> :invalid_path

call.("realm.close", %{})
```

The Lua program read and wrote only through the Realm, and Realm saved
`summary.txt` after the run succeeded. A path outside the root failed before
reaching storage. [Exec guide](https://github.com/agentjido/jido_realm/blob/main/docs/guides/exec.md)
covers arguments, background runs and named checks.

### Combine two Realms in your own Action

An Action reads from one Realm and writes to another with `Jido.Realm.file/5`.
The host binds `:drafts` read-only to a new directory under `System.tmp_dir!()`
and `:review` to a Memory store. The script leaves the temporary directory in
place. Save it as `review.exs`.

```elixir
defmodule Review.Submit do
  use Jido.Action, name: "review_submit", schema: Jido.Joi.object(%{path: Jido.Joi.string()})

  @impl true
  def run(%{path: path}, context) do
    with {:ok, %{content: draft}} <- Jido.Realm.file(context, :drafts, :read, path),
         {:ok, _} <- Jido.Realm.file(context, :review, :create, path, draft <> "-- submitted\n"),
         do: {:ok, context.agent_state}
  end
end

defmodule Review.Agent do
  use Jido.Agent, name: "review_agent", plugins: [Jido.Realm.Plugin]

  realms do
    realm :drafts, profile: :files
    realm :review, profile: :files
  end

  routes do
    signal_source "/review"
    route "review.submit", Review.Submit
  end
end

drafts = Path.join(System.tmp_dir!(), "realm-drafts-#{System.os_time()}")
File.mkdir_p!(drafts)
File.write!(Path.join(drafts, "post.md"), "# Release notes\n")
{:ok, store} = Jido.Realm.Memory.start_link()

agent =
  RealmExamples.start(Review.Agent, %{
    drafts: [root: drafts, grants: [:read]],
    review: [backend: {Jido.Realm.Memory, store}, grants: [:read, :write]]
  })

%{status: :committed} = RealmExamples.call(agent, "review.submit", %{path: "post.md"})

%{reply: %{data: %{content: content}}} =
  RealmExamples.call(agent, "realm.file.read", %{realm: :review, path: "post.md"})

IO.inspect(content)
#=> "# Release notes\n-- submitted\n"

edit = %{realm: :drafts, path: "post.md", content: "replaced"}
%{status: :failed, error: error} = RealmExamples.call(agent, "realm.file.edit", edit)
IO.inspect(error.details.reason)
#=> :permission_denied
```

The Action used Realm names only; the host chose the directory and the store.
`Jido.Realm.copy/3`, `move/3` and `copy_stream/4` transfer files between Realms
in one call. [Files guide](https://github.com/agentjido/jido_realm/blob/main/docs/guides/files.md)

### Run Python in a Docker container

This example needs a running Docker engine and the image cached with
`docker pull python:3.13-alpine`. Each run starts a fresh container that gets
the entry point and declared inputs in a private tmpfs, with networking
disabled. Realm saves only the declared outputs back to the Memory Realm.
Save it as `python.exs`.

```elixir
defmodule Sales.Agent do
  use Jido.Agent, name: "sales_agent", plugins: [Jido.Realm.Plugin]

  realms do
    realm :work, profile: :program
  end
end

python = {Jido.Realm.Runner.Docker, image: "python:3.13-alpine", workspace: :memory}

{:ok, session} =
  Jido.Realm.Session.start_link(
    provider: {Jido.Realm.Placement, :memory},
    runners: %{python: python}
  )

grants = [:open, :close, :read, :write, :run]
agent = RealmExamples.start(Sales.Agent, %{work: [session: session, grants: grants]})
call = fn type, data -> RealmExamples.call(agent, type, Map.put(data, :realm, :work)) end

call.("realm.open", %{})
call.("realm.file.create", %{path: "sales.csv", content: "region,sales\nnorth,120\nsouth,80\n"})

call.("realm.file.create", %{path: "total.py", content: ~S"""
import csv, socket
total = sum(int(row["sales"]) for row in csv.DictReader(open("sales.csv")))
open("total.txt", "w").write(str(total))
try:
    socket.create_connection(("1.1.1.1", 53), timeout=2)
    print("network: open")
except OSError:
    print("network: blocked")
"""})

run = %{runtime: "python", entrypoint: "total.py", inputs: ["sales.csv"],
        outputs: ["total.txt"], timeout_ms: 15_000}
%{reply: %{data: result}} = call.("realm.program.run", run)
IO.inspect({result.status, result.output, result.published})
#=> {:succeeded, "network: blocked\n", ["total.txt"]}

%{reply: %{data: %{content: total}}} = call.("realm.file.read", %{path: "total.txt"})
IO.inspect(total)
#=> "200"

call.("realm.close", %{})
```

The container could not open a network connection, and only `total.txt` came
back. Set `:private_network` on the runner to use a host-approved internal
network instead. The
[Exec guide](https://github.com/agentjido/jido_realm/blob/main/docs/guides/exec.md#run-programs-in-docker-memory-workspaces)
lists the tmpfs and file size limits.

### Publish an HTML page for a reviewer

A presenter keeps a published version of selected files after the Realm
closes. The agent publishes a page, and the host reads it back for an
authenticated viewer. The presenter keeps the page in memory for one hour.
Save it as `artifact.exs`.

```elixir
defmodule Report.Agent do
  use Jido.Agent, name: "report_agent", plugins: [Jido.Realm.Plugin]

  realms do
    realm :work, profile: :files
  end
end

alias Jido.Realm.Artifacts

{:ok, session} = Jido.Realm.Session.start_link(provider: {Jido.Realm.Placement, :memory})
{:ok, store} = Artifacts.start_link(viewers: [:reviewer], retention_ms: 3_600_000)

grants = [:open, :close, :read, :write, :publish]
binding = [session: session, presenter: {Artifacts, store}, grants: grants]
agent = RealmExamples.start(Report.Agent, %{work: binding})
call = fn type, data -> RealmExamples.call(agent, type, Map.put(data, :realm, :work)) end

call.("realm.open", %{})
html = ~S(<link rel="stylesheet" href="report.css"><h1>Q4 report</h1>)
call.("realm.file.create", %{path: "index.html", content: html})
call.("realm.file.create", %{path: "report.css", content: "h1 { color: navy; }"})

paths = ["index.html", "report.css"]
%{reply: %{data: artifact}} = call.("realm.artifact.publish", %{entrypoint: "index.html", paths: paths})
call.("realm.close", %{})

{:ok, %{content: page, headers: headers}} = Artifacts.read(store, :reviewer, artifact.id)
IO.inspect({page, headers["content-security-policy"]})
#=> {"<link rel=\"stylesheet\" href=\"report.css\"><h1>Q4 report</h1>",
#=>  "sandbox allow-scripts; default-src 'none'; script-src 'self'; style-src 'self'; base-uri 'none'; form-action 'none'"}

IO.inspect(Artifacts.read(store, :someone_else, artifact.id))
#=> {:error, :not_found}
```

The page outlived the Realm, and only the configured viewer could read it.
Serve it from a dedicated origin with the returned headers. A bundle holds up
to 32 UTF-8 files and 1 MiB. [Artifacts guide](https://github.com/agentjido/jido_realm/blob/main/docs/guides/artifacts.md)

### Save a working tree and reopen it

`Jido.Realm.Host` is the API for trusted host code; it needs no agent. Named
profiles choose a provider, a policy and a snapshot store. Add this to
`config/config.exs` (create the file if your project has none):

```elixir
import Config

config :jido_realm,
  profiles: %{
    build: %{provider: :memory, policy: [:read, :write, :execute, :save],
             tools: ["cp"], store: "reports"},
    review: %{provider: :memory, policy: [:read, :import], store: "reports"}
  },
  stores: %{"reports" => Path.expand("../tmp/realm-snapshots", __DIR__)}
```

This script writes a file, runs a command, and saves the tree to
`tmp/realm-snapshots` in your project, where it stays until you delete it. It
also writes the snapshot reference to `snapshot.json`. Save it as `save.exs`.

```elixir
alias Jido.Realm.Host

{:ok, workspace} = Host.open(profile: :build)
:ok = Host.write(workspace, "reports/draft.txt", "hello\n")
{:ok, run} = Host.run(workspace, ["cp", "draft.txt", "final.txt"], cwd: "reports")
IO.inspect({run.status, run.exit_status})
#=> {:exited, 0}

{:ok, saved} = Host.save(workspace)
:ok = Host.close(workspace)
File.write!("snapshot.json", Jason.encode!(saved))
```

Run `mix run save.exs`, then reopen the tree in a new BEAM with the read-only
`review` profile. Save this as `reopen.exs` and run `mix run reopen.exs`:

```elixir
alias Jido.Realm.Host

saved = "snapshot.json" |> File.read!() |> Jason.decode!()
{:ok, review} = Host.open(profile: :review, from: saved)

IO.inspect(Host.read(review, "reports/final.txt"))
#=> {:ok, "hello\n"}

{:error, error} = Host.write(review, "reports/final.txt", "changed\n")
IO.inspect(error.code)
#=> :policy_denied

:ok = Host.close(review)
```

The snapshot reference is plain JSON, so you can store it anywhere and reopen
the tree after a restart as long as the store directory survives. The
[host guide](https://github.com/agentjido/jido_realm/blob/main/HOST.md) covers
revision-checked edits, command recovery and deployment.

## Configuration essentials

Realm configuration lives under `:jido_realm`: host profiles and snapshot
stores (as in the last example), Shell guardrails, and GitHub adapter
credentials. Sessions and grants are runtime values that your application
passes when it starts an agent. Three defaults matter before you expose Realm
to an agent:

- A file-only binding without `grants:` allows every operation (`grants: :all`).
  List grants explicitly.
- `Jido.Realm.Host.open/1` without a profile or `policy:` uses `:full_access`,
  which allows OS execution. Pick `:read_only` or `:workspace_write` for code
  that serves an agent.
- The local Sandbox provider runs commands as the current OS user, with that
  user's access to files and the network. Use a container runner for untrusted
  code.

A session for one job, closed when the process that started it exits, with a
shorter run cap and no write grant:

```elixir
root = Path.join(System.tmp_dir!(), "realm-job-#{System.os_time()}")

{:ok, session} =
  Jido.Realm.Session.start_link(
    provider: {Jido.Realm.Placement, {:local, root}},
    runners: %{lua: {Jido.Realm.Runner.Lua, []}},
    max_run_ms: 5_000,
    owner: self()
  )

bindings = %{work: [session: session, grants: [:open, :close, :read, :run]]}
```

`root` must not exist yet; the session creates it on open and deletes it on
close. The `Jido.VFS` S3 adapter also needs the optional `{:ex_aws, "~> 2.8"}`,
`{:ex_aws_s3, "~> 2.6"}` and `{:sweet_xml, "~> 0.6"}` dependencies.
[Migration guide: configuration](https://github.com/agentjido/jido_realm/blob/main/docs/guides/migrating-from-shell-and-vfs.md#move-the-configuration-to-jido_realm)

## When to use something else

- Use Jido without Realm when your agents don't touch files or run programs.
- Use `Jido.VFS` or `Jido.Shell` directly, from this package, when trusted
  code needs a filesystem abstraction or shell session and no agent is
  involved.
- Replace the standalone `jido_vfs`, `jido_shell` and `jido_workspace`
  packages with Realm. They are in maintenance mode, and installing them next
  to Realm defines the same modules twice.

## Documentation

Start here:

- [First Realm](https://github.com/agentjido/jido_realm/blob/main/docs/guides/first-realm.md): open a managed Realm, write a note and close it, step by step.
- [`Jido.Realm`](https://github.com/agentjido/jido_realm/blob/main/lib/jido_realm.ex) and [`Jido.Realm.Plugin`](https://github.com/agentjido/jido_realm/blob/main/lib/jido_realm/plugin.ex): the agent API and its declarations.
- [Realm host API](https://github.com/agentjido/jido_realm/blob/main/HOST.md): working trees, policy, commands and snapshots from host code.

Give agents more to do:

- [Files](https://github.com/agentjido/jido_realm/blob/main/docs/guides/files.md), [Exec](https://github.com/agentjido/jido_realm/blob/main/docs/guides/exec.md), [Services](https://github.com/agentjido/jido_realm/blob/main/docs/guides/services.md) and [Artifacts](https://github.com/agentjido/jido_realm/blob/main/docs/guides/artifacts.md): each agent-facing operation in depth.
- [Providers](https://github.com/agentjido/jido_realm/blob/main/docs/guides/providers.md): Memory, Local, VFS, Sprite and shared Docker checkouts.
- [Examples](https://github.com/agentjido/jido_realm/blob/main/examples/README.md): tested workflows on memory, Docker and Apple Container.

Run and ship work from the host:

- [Sandbox](https://github.com/agentjido/jido_realm/blob/main/SANDBOX.md) and [Deploy](https://github.com/agentjido/jido_realm/blob/main/DEPLOY.md): execution environments, retained services, and deploying a saved tree.
- [Shell](https://github.com/agentjido/jido_realm/blob/main/docs/guides/shell/README.md) and [VFS](https://github.com/agentjido/jido_realm/blob/main/docs/guides/vfs/README.md): the bundled libraries on their own.

## Versions and support

- Current release: none on Hex. The `main` branch is version 0.1.0, installed
  from GitHub with a pinned `ref:`. The project follows Semantic Versioning;
  before 1.0, any commit can change the API.
- Supported: Elixir 1.18 or later on OTP 27 to 29. CI tests Elixir 1.18 on
  OTP 27 and 28, 1.19 on OTP 28, and 1.20 on OTP 29.
- Maintenance: only `main` receives features, fixes and security fixes. There
  are no older release lines.
- Security: the repository has no private reporting channel yet. Don't report
  vulnerabilities in public issues; ask a maintainer on the
  [Jido Discord](https://jido.run/discord) for a private contact. Changes are
  recorded in the [changelog](https://github.com/agentjido/jido_realm/blob/main/CHANGELOG.md).

## Community and contributing

- [Join the Jido Discord](https://jido.run/discord)
- [Report an issue](https://github.com/agentjido/jido_realm/issues)
- [Contributing](https://github.com/agentjido/jido_realm/blob/main/CONTRIBUTING.md): development setup, quality checks, test suites and code layout

## License

[Apache-2.0](https://github.com/agentjido/jido_realm/blob/main/LICENSE)
