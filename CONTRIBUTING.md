# Contributing to Jido Realm

Thank you for your interest in contributing to Jido Realm!

## Development Setup

1. Clone the repository
2. Run `mix setup` to install dependencies and git hooks
3. Run `mix test` to verify everything works

## Quality Standards

Before submitting a PR, ensure:

- `mix quality` passes (format, compile warnings, strict Credo, Dialyzer, and Doctor).
- `mix test.coverage` reports at least 90% coverage.
- All tests pass

`mix test` runs the unit tests. `mix test.integration` runs each integration
example in a separate BEAM instance. `mix test.coverage` preserves this separation
and combines the example coverage with the unit test coverage. The report is
`cover/excoveralls.json`. Each run removes the old example coverage data first.

The OTP tests instrument the target module in each child BEAM instance. They
export its coverage before shutdown and before an expected runtime restart.
The final report combines these exports with the controller coverage. It includes
all application source in `lib/` and `src/`. It excludes test support code.
The command fails if the combined source coverage is below 90%.

For the Docker tests, install Docker and `alpine:latest`, then run
`JIDO_SANDBOX_DOCKER=1 mix test.coverage`. The backend does not pull images.
Tests that require unavailable services remain skipped. Read the test counts
and exclusions with the coverage result.

Use a matching Elixir and OTP build for Dialyzer. The shared CI quality job uses
Elixir 1.20 and OTP 29. A build compiled for a different OTP version can cause
errors when Dialyzer reads protocol debug data.

## Test suites

Run `mix jido_realm.doctor` from the package root after `mix deps.get` and
`mix compile` to check the host prerequisites for each test lane. Run the
matching integration lane for provider evidence.
[Integration ladder](https://github.com/agentjido/jido_realm/blob/main/test/integration/README.md) ·
[Production delivery plan](https://github.com/agentjido/jido_realm/blob/main/docs/plans/realm-production-delivery.md)

`mix test test/integration` runs the integration ladder. It covers named
Realms, file and transfer contracts, and policy checks. Its `realm_case`
macro runs each agent job using the named bindings for that case.

`mix test.realm --trace` runs the
[Realm example suite](https://github.com/agentjido/jido_realm/blob/main/examples/realm/README.md)
and the integration ladder. It starts with agent jobs for saving a note and
copying it between Realms. The Lua and Apple Container examples provide
runnable references for execution and service previews. The
[conformance map](https://github.com/agentjido/jido_realm/blob/main/docs/conformance-map.md)
describes the underlying contracts.

### Basic file conformance suite

```sh
mix test --only realm_file_contract --trace
```

Both bindings run the same exercises through a live Jido agent. To add a
binding, register a fixture in the test module.

```elixir
use Jido.Realm.Conformance.Files,
  bindings: [local: LocalFixture, memory: MemoryFixture]
```

A fixture implements `prepare(context)` and supplies four things.

| Responsibility | Local | Memory |
| --- | --- | --- |
| Provision an isolated store | Create a temp directory. | Start a fresh supervised store process. |
| Bind the agent to that store | Return `runtime_options: [root: root]`. | Return `runtime_options: [backend: {Memory, store}]`. |
| Observe the store directly | Return an `observe` function that reads with `File.read/1`. | Return an `observe` function that reads the store state. |
| Release the store | Register temp directory removal with `on_exit/1`. | Let ExUnit stop the supervised store. |

The observer returns `{:ok, bytes}` or `{:error, :not_found}` for a missing
file. The shared tests use Realm Signals to make all changes and use the
observer to check where those changes landed. The harness starts the same
agent for every binding. See the
[conformance hardening scope](https://github.com/agentjido/jido_realm/blob/main/docs/plans/realm-case-hardening.md)
for the file contracts tested before program execution.

## Code layout

| Code | Responsibility |
| --- | --- |
| [Realm](https://github.com/agentjido/jido_realm/blob/main/lib/jido_realm.ex) | Agent calls, grants, and transfer between Realms. |
| [Plugin](https://github.com/agentjido/jido_realm/blob/main/lib/jido_realm/plugin.ex) and [FileAction](https://github.com/agentjido/jido_realm/blob/main/lib/jido_realm/file_action.ex) | Agent declarations, host binding, and Jido Signal input and replies. |
| [Profile](https://github.com/agentjido/jido_realm/blob/main/lib/jido_realm/profile.ex), [Session](https://github.com/agentjido/jido_realm/blob/main/lib/jido_realm/session.ex), and [Provider](https://github.com/agentjido/jido_realm/blob/main/lib/jido_realm/provider.ex) | Required capabilities, open and close, and provider leases. |
| [VFS and Sprite providers](https://github.com/agentjido/jido_realm/tree/main/lib/jido_realm/provider) | Borrow a VFS store, or attach to or allocate a Sprite. |
| [Files](https://github.com/agentjido/jido_realm/blob/main/lib/jido_realm/files.ex) and [file backends](https://github.com/agentjido/jido_realm/tree/main/lib/jido_realm/files) | File operation validation, normalized results, and storage. |
| [Runner](https://github.com/agentjido/jido_realm/blob/main/lib/jido_realm/runner.ex), [RunAction](https://github.com/agentjido/jido_realm/blob/main/lib/jido_realm/run_action.ex), and [execution adapters](https://github.com/agentjido/jido_realm/tree/main/lib/jido_realm/runner) | Program requests, limits, diagnostics, and runtime bindings. |
| [Artifacts](https://github.com/agentjido/jido_realm/blob/main/lib/jido_realm/artifacts.ex) | Bundle validation, saved versions, viewer access, and retention. |
| [Preview](https://github.com/agentjido/jido_realm/blob/main/lib/jido_realm/preview.ex) | Adapter contract and route lookup for the host gateway. |
| [Conformance support](https://github.com/agentjido/jido_realm/tree/main/test/support/conformance) | Test agents, host bindings, fault controls, and direct observers. |

## Dependency updates

Dependabot checks the root and the coding agent workbench weekly. CI runs
`mix hex.audit` on both locks and on the Apple edit fixture.

When Audit flags `test/integration/09_model_driven_files/apple_edit_fixture/mix.lock.seed`,
update the fixture by hand. Dependabot does not read `.seed` files. Copy the
seed pair to a temporary directory as `mix.exs` and `mix.lock`, as the Docker
build does. Adjust any affected exact pins, update the affected packages with
`mix deps.update`, then run `mix deps.get --check-locked` and `mix hex.audit`.
Copy both files back under their `.seed` names.

## Commit Messages

We use conventional commits:

- `feat:` - New features
- `fix:` - Bug fixes
- `docs:` - Documentation changes
- `test:` - Test changes
- `chore:` - Maintenance tasks

## Code Style

- Follow standard Elixir conventions
- Keep functions small and focused
- Add typespecs to public functions
- Document public modules and functions
