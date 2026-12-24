# Jido.Realm.Host Usage Rules

## For LLM Tool Builders

## Scope Boundary

- The host sets provider orchestration, runtime policy, and Sprite bindings.
- Keep host deployment authority separate from Realm agent grants.
- Use the public Shell and VFS APIs. `:jido_realm` starts both; see `usage-rules/shell.md` and `usage-rules/vfs.md`.

### Allowed Operations

- Read/write files in workspace artifacts
- List directory contents
- Create/delete directories and files
- Capture and replace workspace files with a revision check
- Run shell commands in a workspace session

### Path Rules

- A workspace opened without `:profile` takes absolute paths (start with `/`)
- A workspace opened with `:profile` takes relative paths
- Path traversal (`..`) is blocked
- Paths are case-sensitive
- Without `:profile`, multiple slashes are normalized; a profile rejects empty components

### Session Rules

- `run/3` auto-starts a workspace session if needed
- Sessions are tied to a single workspace id
- Use `close/1` to stop session and unmount filesystems

### Backend Rules

- Root mount defaults to in-memory adapter
- Custom `Jido.VFS` adapters are supported via `open/1` options
- Workspace file operations route through `Jido.Shell.VFS`
