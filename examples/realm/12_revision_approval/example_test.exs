Code.require_file("example.ex", __DIR__)
Code.require_file("script.ex", __DIR__)

defmodule Jido.Realm.Examples.RevisionApprovalTest do
  use ExUnit.Case, async: false

  alias Jido.AgentServer, as: Server
  alias Jido.Realm.Examples.RevisionApproval, as: App
  alias Jido.Realm.Examples.RevisionApproval.{Edit, Read, Script}
  alias Jido.Realm.Memory

  @moduletag :realm_example
  @moduletag :tmp_dir
  @source "answer.ex"
  @original "def value, do: 41\n"
  @updated "def value, do: 42\n"
  @other "# Another author\ndef value, do: 41\n"
  @instructions "Keep the function name.\n"

  setup %{tmp_dir: tmp} do
    Process.register(self(), Script)
    on_exit(fn -> File.rm_rf!(tmp) end)
    key = make_ref()
    :ok = :telemetry.attach(key, [:jido, :action, :start], &__MODULE__.observe/4, self())
    on_exit(fn -> :telemetry.detach(key) end)

    store = __MODULE__.Files
    start_supervised!({Memory, name: store})
    :ok = Memory.run(store, :create, @source, @original)
    :ok = Memory.run(store, :create, "guide.txt", @instructions)
    reviews = __MODULE__.ReviewStore
    Process.register(start_supervised!({Agent, fn -> :idle end}), reviews)
    instance = __MODULE__.Instance
    persistence = {Jido.Persistence.File, path: tmp}

    start_supervised!(
      {Jido,
       name: instance,
       namespace: "realm/review/#{Jido.Id.uuid7()}",
       persistence: persistence,
       agent_server: [turn_timeout: 60_000]}
    )

    assert {:ok, server} = App.start(instance, store, "editor")
    assert :ok = Server.await_ready(server)

    on_exit(fn ->
      refute Process.alive?(server)
      refute Process.whereis(store)
      refute Process.whereis(reviews)
    end)

    %{
      store: store,
      server: server,
      reviews: reviews,
      first: read(store, @source),
      guide: read(store, "guide.txt")
    }
  end

  def observe(_, _, %{action: action}, owner) when action in [Read, Edit],
    do: send(owner, {:started, action})

  def observe(_, _, _, _), do: :ok

  test "the host approves the exact proposal once", c do
    review = propose(c, c.first)
    assert review.diff == "-def value, do: 41\n+def value, do: 42\n"
    %{active_turn_id: turn, waits: [wait]} = Server.status(c.server)
    match = Enum.find(wait.options, &(&1.name == "approved")).match
    input = %{path: @source, revision: review.revision, content: @updated}
    context = %{reviews: c.reviews, jido_tool_call_id: review.call_id}
    assert {:error, _} = Edit.run(input, context)
    assert {:error, :stale_review} = decide(c, %{review | call_id: "different"}, :approved)
    assert {:error, :stale_review} = decide(c, %{review | diff: "different"}, :approved)
    assert_store(c, c.first)
    assert %{status: :completed} = finish(c, review, :approved)
    assert_received {:started, Edit}
    assert_received {:model, %{"replace" => %{"status" => "written"}}}
    updated = read(c.store, @source)
    assert updated.content == @updated
    refute updated.revision == c.first.revision
    assert {:error, :stale_review} = decide(c, review, :approved)
    assert {:error, _} = Edit.run(input, Map.put(context, :review_request, match.request_id))

    if review.scope == :call do
      data = Map.put(match, :actor_id, "maintainer")
      replay = Jido.Signal.new!("jido.ai.review.approved", data, source: "/host/reviewer")
      assert {:error, :stale_wait} = Server.call(c.server, replay, resume_wait: {turn, wait.id})
    end

    assert_store(c, updated)
  end

  test "a stale approval cannot overwrite another writer and a fresh review can proceed", c do
    review = propose(c, c.first)
    assert :ok = Memory.run(c.store, :edit_revision, @source, {review.revision, @other})
    other = read(c.store, @source)
    assert other.content == @other
    refute other.revision == review.revision
    assert %{status: :completed} = finish(c, review, :approved)
    assert_received {:started, Edit}
    assert_received {:model, %{"replace" => %{"status" => "conflict"}}}
    assert_store(c, other)

    next = propose(c, other)
    refute next.review_id == review.review_id
    assert next.diff == " # Another author\n-def value, do: 41\n+def value, do: 42\n"
    assert {:error, :stale_review} = decide(c, review, :approved)
    assert_store(c, other)
    assert %{status: :completed} = finish(c, next, :approved)
    assert_received {:started, Edit}
    assert_received {:model, %{"replace" => %{"status" => "written"}}}
    updated = read(c.store, @source)
    assert updated.content == "# Another author\n" <> @updated
    refute updated.revision == other.revision
    assert_store(c, updated)
  end

  test "denial never writes and only an explicit continuation permits the guide read", c do
    review = propose(c, c.first)
    result = finish(c, review, :denied)

    case review.scope do
      :call ->
        assert %{status: :completed, tool_errors: 1} = result
        assert_received {:model, %{"replace" => refusal}}
        assert %{"error" => %{"type" => "tool_review_denied"}} = refusal
        refute inspect(refusal) =~ "maintainer"
        assert_received {:started, Read}
        assert_received {:model, %{"guide" => %{"content" => @instructions}}}

      :group ->
        # A host that requires continuation must check the Core feature explicitly.
        refute System.get_env("JIDO_REQUIRE_CALL_REVIEW") == "1",
               "This Core version only supports group review. Use a build with per-call review."

        assert %{status: :blocked, reason_code: :review} = result
    end

    assert {:error, :stale_review} = decide(c, review, :approved)
    assert_store(c, c.first)
  end

  test "an identical edit from a different request or call cannot take the grant", c do
    input = %{path: @source, revision: c.first.revision, content: @updated}

    for scope <- [:group, :call] do
      grant =
        {:approved, "review", {"request", "replace", scope, @source, c.first.revision, @updated}}

      Agent.update(c.reviews, fn _ -> grant end)
      context = %{reviews: c.reviews, review_request: "request", jido_tool_call_id: "replace"}
      assert {:error, _} = Edit.run(input, %{context | review_request: "other"})
      assert {:error, _} = Edit.run(input, %{context | jido_tool_call_id: "other"})

      if scope == :call,
        do: assert({:error, _} = Edit.run(input, Map.delete(context, :jido_tool_call_id)))

      assert Agent.get(c.reviews, & &1) == grant
    end

    assert_store(c, c.first)
  end

  test "a wait closed outside the host cannot leave a write grant behind", c do
    review = propose(c, c.first)
    assert :ok = Server.cancel_turn(c.server, Server.status(c.server).active_turn_id)
    assert {:error, :stale_review} = decide(c, review, :approved)
    assert Agent.get(c.reviews, & &1) == :idle
    assert_store(c, c.first)
  end

  defp propose(c, source) do
    dispatch = {:named, target: {:name, Script}, delivery_mode: :async}
    services = %{jido_ai_dispatch: dispatch, jido_ai_inference_client: Script}
    pending = App.submit(c.server, c.reviews, services)
    assert {:ok, %{status: :waiting, waits: [wait]}} = Server.await(pending, 15_000)
    assert_receive {:signal, %{type: "jido.ai.review.requested", data: data}}, 2_000

    assert {:error, :invalid_proposal} =
             App.present(c.reviews, c.store, wait, %{data | review_id: "wrong-review"})

    assert {:ok, review} = App.present(c.reviews, c.store, wait, data)
    assert {:error, :review_pending} = App.present(c.reviews, c.store, wait, data)
    assert review.path == @source
    assert review.revision == source.revision
    assert review.call_id == "replace"
    assert review.scope == Map.get(App.policy(), :review_scope, :group)
    if review.scope == :call, do: assert(data.tool_call_id == review.call_id)
    assert_received {:started, Read}
    assert_received {:model, %{}}
    assert_received {:model, %{"inspect" => %{"content" => content, "revision" => revision}}}
    assert {content, revision} == {source.content, source.revision}
    assert_store(c, source)
    review
  end

  defp decide(c, review, choice),
    do: App.decide(c.server, c.reviews, review, choice, "maintainer")

  defp finish(c, review, choice) do
    assert {:ok, %{status: :committed, reply: %{data: result}}} = decide(c, review, choice)
    result
  end

  defp read(store, path) do
    assert {:ok, file} = Memory.run(store, :read_revision, path, nil)
    file
  end

  defp assert_store(c, expected) do
    assert read(c.store, @source) == expected
    assert read(c.store, "guide.txt") == c.guide
    refute_received {:started, _}
    refute_received {:model, _}
  end
end
