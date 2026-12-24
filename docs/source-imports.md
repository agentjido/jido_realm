# Source provenance

Realm combines the agent-facing API, the host controls for environments,
command recovery, and deployment, and the `Jido.Shell` and `Jido.VFS`
libraries. The repository retains the host implementation history.

## Realm sources, November 21, 2026

The import contained 240 files. The SHA-256 digest of the sorted paths and
file digests was
`89bc93d6bd3bac9052e71079bc989a4adccc7eaafd10ca9c16f04b4dd0496e35`.

## Jido.VFS and Jido.Shell, December 24, 2026

`Jido.VFS` and `Jido.Shell` moved into Realm from their standalone
repositories, which are now in maintenance mode. See
[jido_realm#62](https://github.com/agentjido/jido_realm/issues/62).

| Source | Revision | `lib` and `test` files | Digest of sorted paths and file digests |
| --- | --- | --- | --- |
| [agentjido/jido_vfs](https://github.com/agentjido/jido_vfs) | `1dd5e49b714afc60f94849186159ee0b277b767b` | 66 | `6ed00d5cb6e299672d6a0287290198f8ae0cc3688650403838233674377c1063` |
| [agentjido/jido_shell](https://github.com/agentjido/jido_shell) | `94b86abd716e8ca11af9e3515a872df8c1a1251e` | 116 | `c3b942b37f26f0749943dd0b9e697bb7937eeb141287a4dcf524f6efd9b3f728` |

The sources were copied at jido_vfs `ae7372a9` and jido_shell `9569f21d`. The
later commits listed above only removed a hand-written entry from each
`CHANGELOG.md`; the archived copies include that change, and the `lib` and
`test` digests are the same at both revisions.

Each digest is the SHA-256 of `<path> <sha256 of file>` lines for every
tracked file under `lib` and `test` at that revision, sorted by path. Library
modules and tests keep their paths, except:

- Test support moved to `test/support/jido_vfs/` and `test/support/jido_shell/`.
  Realm's MinIO helper replaced the VFS copy.
- The Shell API contract is `test/plumbline/shell_api_test.exs`.
- The VFS atomic capture test is `test/jido_vfs/atomic_capture_test.exs`.
- `Jido.VFS.Application`, `Jido.Shell.Application` and the
  `jido_vfs.install` and `jido_shell.install` tasks were replaced by the
  `:jido_realm` application and `mix jido_realm.install`.
- The VFS Jido v3 contract script became
  `test/jido_vfs/jido_v3_contract_test.exs`.
- The private cross-filesystem copy helpers moved from `lib/jido_vfs.ex` to
  `Jido.VFS.CopyBetween`, so the file meets Realm's required 1500-line limit.
- The Shell atom-leak test tolerates atoms that other suites create in the
  shared VM and also checks that session IDs never become atoms.

Guides moved to `docs/guides/vfs/` and `docs/guides/shell/`, usage rules to
`usage-rules/`, and each change log, with its v3 compatibility record, to
`docs/archive/`. Imported files were reformatted with Realm's formatter.

Both standalone repositories carry the same Apache 2.0 license as Realm. See
[LICENSE](../LICENSE).
