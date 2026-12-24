# Jido Agent Integration

`Jido.VFS` is the storage abstraction layer in the Jido ecosystem. It ships in
`jido_realm`, which depends on consolidated `jido` for the Realm agent API, but
no `Jido.VFS` module calls into `jido`. Libraries, services, shells, and agents
can use it directly without starting an agent.

## Recommendation

Keep agent concerns out of the `Jido.VFS` modules.

Reasons:

- `Jido.VFS` is useful outside agent runtimes.
- Filesystem adapters and tool/action wrappers evolve at different rates.
- Agent-safe defaults are policy decisions, not storage-abstraction concerns.

## Better pattern

Keep `Jido.VFS` as the adapter/core layer and expose agent tools in one of these forms:

- Thin action modules in the consuming app.
- `Jido.Realm`, which grants agents scoped file access.
- A tool pack in a separately maintained ecosystem integration package.

## Suggested default action set

Safe-by-default read actions:

- `ReadFile`
- `ReadStream`
- `ListContents`
- `Stat`
- `FileExists`
- `GetVisibility`
- `ListRevisions`
- `ReadRevision`

Opt-in mutation actions:

- `WriteFile`
- `WriteStream`
- `DeleteFile`
- `MoveFile`
- `CopyFile`
- `CopyBetweenFilesystems`
- `CreateDirectory`
- `DeleteDirectory`
- `SetVisibility`
- `Commit`
- `Rollback`
- `Clear`

## Recommended policy boundary

For autonomous agents, split actions into at least two tool groups:

- Read-only filesystem inspection tools.
- Mutating filesystem tools that are explicitly enabled by the host application.

This mirrors how other Jido packages separate safe browsing/status operations from state-changing operations.

## Action context shape

The cleanest integration point is to pass a configured filesystem through action context:

```elixir
%{
  filesystem: Jido.VFS.Adapter.Local.configure(prefix: "/workspace")
}
```

Alternative patterns that also work:

- Resolve a named filesystem module that uses `Jido.VFS.Filesystem`.
- Look up the adapter/config from application config for multi-tenant agents.

The consuming application declares consolidated Jido as its dependency.
Keep the Action wrapper in that application. VFS has no required Jido dependency.

## Example action wrapper

```elixir
defmodule MyApp.Actions.ReadFile do
  use Jido.Action,
    name: "read_file",
    description: "Read a file from the configured virtual filesystem",
    schema: Jido.Joi.object(%{path: Jido.Joi.string()})

  @impl true
  def run(params, %{filesystem: filesystem}) do
    case Jido.VFS.read(filesystem, params.path) do
      {:ok, contents} -> {:ok, %{path: params.path, contents: contents}}
      {:error, error} -> {:error, error}
    end
  end
end
```

## Conclusion

`Jido.VFS` should support Jido agents well, but through composition rather than a dependency on `jido` inside its modules.

If the ecosystem wants a default tool pack, it should likely live next to this package, not inside its runtime core.

## Executable v3 contract

`test/jido_vfs/jido_v3_contract_test.exs` compiles the exact Action example
above. It reads a temporary local file through `Jido.Exec.run/3` and checks
invalid input refusal. It runs with `mix test`.
