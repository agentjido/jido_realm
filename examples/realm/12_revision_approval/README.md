# 12 Approve one file revision

An editor proposes a change to `answer.ex`. The reviewer sees the relative
path, the revision from the read and the exact change.

```diff
-def value, do: 41
+def value, do: 42
```

If someone adds a comment during the review, the first approval reports
a conflict. A new read and a new approval preserve the comment and change
the answer to 42.

## Run it

From the Jido Realm root with the dependencies installed, run the lesson
or the full offline suite.

```sh
mix test examples/realm/12_revision_approval/example_test.exs --trace
mix test.realm --trace
```

The fixture uses Memory, local File persistence and a scripted model.
It needs no model credentials, containers or live services. The tests
start and stop the file store, review store and Jido instance. They
remove the temporary persistence directory.

## Follow the edit

1. The [test host](example_test.exs) creates the source and `guide.txt`.
   In the [application](example.ex), `start/3` binds a files-only Realm
   to `:work` through `Jido.Realm.Plugin`. The agent has explicit
   `:read` and `:write` grants. The provider and its handle stay with
   the host. Use registered names for the two stores so the wait can be
   saved without process IDs.
2. `submit/3` sets the review policy on the host's request. The
   [scripted client](script.ex) asks ReAct to run `read_source`. It
   uses the returned revision and text to propose one `edit_source`.
3. `present/4` checks the trusted review event against the pending wait.
   It accepts a single edit to the allowed path. It reads the current
   revision before showing the diff. The host keeps the replacement
   bytes with the original tool call ID and request ID. The Action checks the
   request ID even on older versions that omit the call ID. When Core sends
   a call ID, that ID must match too.
4. Authenticate the reviewer before calling `decide/5`. The example
   supplies a test identity. The host checks that the wait is open and
   consumes the stored review once. Changing a displayed field or replaying
   a decision cannot authorize a write. Only the exact approved arguments
   can consume the write grant.
5. The Edit Action calls `Realm.file/5` with `:edit_revision`. Memory
   checks the revision and writes in a single store operation. A
   `:conflict` consumes the approval. The caller must start a fresh read
   and review. The tests use direct provider reads to check the resulting
   bytes and revisions separately from the model response.

## Denial and compatibility

With [individual review](https://github.com/agentjido/jido/pull/772),
`policy/0` selects sequential tools, `review_scope: :call` and
`on_denial: :continue`. The next model request contains a safe
`tool_review_denied` result. The script reads the guide and finishes.
It cannot reuse the denied grant.

The packaged Jido 3.0.0-beta.3 supports group review only. The host
accepts only a single edit in that group. Denial stops the request.
The same tests check the applicable behavior with each version.
The package keeps its released dependency constraint. To require continuation
in a host with a newer Core, run the strict check below. It fails on a
group-only version.

```sh
JIDO_REQUIRE_CALL_REVIEW=1 mix test examples/realm/12_revision_approval/example_test.exs
```

## Limits

This host handles one job at a time. It accepts review events only from
its own AgentServer. The in-memory approval store and files live for the
life of the test. File persistence alone cannot recover these resources.
The write and the Turn commit are separate operations. After a timeout
or crash, inspect the file before deciding whether to request another
edit. Other providers must support [revision checks](../../../docs/guides/files.md)
to use this pattern.
