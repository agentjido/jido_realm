defmodule Jido.Realm.Examples.RevisionApproval.Read do
  @moduledoc "Keep the revision with each source read."
  alias Jido.Joi
  alias Jido.Realm

  use Jido.Action,
    name: "read_source",
    description: "Read a file and its revision",
    schema: Joi.object(%{path: Joi.enum(["answer.ex", "guide.txt"])}),
    output_schema:
      Joi.object(%{path: Joi.string(), revision: Joi.string(), content: Joi.string()})

  @impl true
  def run(%{path: path}, context) do
    with {:ok, file} <- Realm.file(context, :work, :read_revision, path) do
      {:ok, Map.take(file, [:path, :revision, :content])}
    end
  end
end

defmodule Jido.Realm.Examples.RevisionApproval.Edit do
  @moduledoc "Replace the reviewed file at its original revision."
  alias Jido.Joi

  use Jido.Action,
    name: "edit_source",
    description: "Replace answer.ex at the revision returned by read_source",
    schema:
      Joi.object(%{path: Joi.enum(["answer.ex"]), revision: Joi.string(), content: Joi.string()}),
    output_schema: Joi.object(%{status: Joi.string()})

  @impl true
  def run(%{path: path, revision: revision, content: bytes}, context) do
    # The host puts only this proposal in the store. Use the grant once,
    # even when the provider reports a conflict.
    request = Map.get(context, :review_request)
    call = Map.get(context, :jido_tool_call_id, :legacy)

    allowed =
      Agent.get_and_update(context.reviews, fn
        {:approved, _id, {^request, id, scope, ^path, ^revision, ^bytes}}
        when id == call or (scope == :group and call == :legacy) ->
          {true, :idle}

        other ->
          {false, other}
      end)

    if allowed do
      case Jido.Realm.file(context, :work, :edit_revision, path, {revision, bytes}) do
        {:ok, _} -> {:ok, %{status: "written"}}
        {:error, :conflict} -> {:ok, %{status: "conflict"}}
        {:error, _} -> {:error, Jido.Error.execution_error("Edit failed")}
      end
    else
      {:error, Jido.Error.execution_error("No matching approval")}
    end
  end
end

defmodule Jido.Realm.Examples.RevisionApproval.Editor do
  @moduledoc "A ReAct agent with access to two file tools."
  use Jido.AI.Agent, name: "revision_editor", plugins: [Jido.Realm.Plugin]

  realms do
    realm(:work, profile: :files)
  end

  ai do
    reasoning Jido.AI.Reasoning.ReAct do
      model("openai:gpt-4o-mini")
      instructions("Read before editing. Stop on conflict. After refusal, only read guide.txt.")

      limits do
        model_calls(4)
        tool_rounds(3)
        tool_calls(3)
        elapsed_ms(45_000)
        retries(0)
      end
    end

    tools do
      action(Jido.Realm.Examples.RevisionApproval.Read)
      action(Jido.Realm.Examples.RevisionApproval.Edit)
    end
  end
end

defmodule Jido.Realm.Examples.RevisionApproval do
  @moduledoc "The host binds the Realm and owns each decision."
  alias Jido.AgentServer
  alias Jido.Realm.{Memory, Plugin}
  alias Jido.Realm.Examples.RevisionApproval.Editor

  @individual %{execution: :sequential, review_scope: :call, on_denial: :continue}

  def start(instance, store, id) do
    binding = [backend: {Memory, store}, grants: [:read, :write]]

    Jido.start_agent(instance, Editor,
      id: id,
      plugin_runtime_options: [{Plugin, bindings: %{work: binding}}]
    )
  end

  def policy do
    options =
      case Jido.AI.Toolset.select([], @individual) do
        {:ok, %{review_scope: :call, on_denial: :continue}} -> @individual
        {:ok, _} -> %{}
      end

    Map.put(options, :review, ["edit_source"])
  end

  def submit(server, reviews, services) do
    request =
      Editor.request_signal!(%{
        input: "Change the answer to 42.",
        tool_policy: policy()
      })

    context = Map.merge(services, %{reviews: reviews, review_request: request.id})
    AgentServer.submit(server, request, context: context)
  end

  def present(reviews, store, wait, request) do
    with %{match: match} <- Enum.find(wait.options, &(&1.name == "approved")),
         true <- Map.take(request, Map.keys(match)) == match,
         [%{name: "edit_source", id: id, arguments: args}] <- request.tool_calls,
         true <- Map.get(match, :tool_call_id, id) == id,
         %{"path" => "answer.ex" = path, "revision" => revision, "content" => content}
         when is_binary(content) <- args,
         {:ok, %{revision: ^revision, content: before}} <-
           Memory.run(store, :read_revision, path, nil) do
      review = %{
        review_id: match.review_id,
        wait_id: wait.id,
        call_id: id,
        path: path,
        revision: revision,
        scope: if(Map.has_key?(match, :tool_call_id), do: :call, else: :group),
        diff: diff(before, content)
      }

      grant = {match.request_id, id, review.scope, path, revision, content}

      Agent.get_and_update(reviews, fn
        :idle -> {{:ok, review}, {:pending, review, match, grant}}
        other -> {{:error, :review_pending}, other}
      end)
    else
      _ -> {:error, :invalid_proposal}
    end
  end

  # Only the host can authenticate the actor and release a saved proposal.
  def decide(server, reviews, review, choice, actor) when choice in [:approved, :denied] do
    status = AgentServer.status(server)

    with {:ok, match} <- take_review(reviews, review, choice, status.waits) do
      data = Map.put(match, :actor_id, actor)
      signal = Jido.Signal.new!("jido.ai.review.#{choice}", data, source: "/host/reviewer")

      try do
        AgentServer.call(server, signal, delivery(review, status.active_turn_id))
      after
        # A budget stop or cancellation can prevent the tool from consuming its grant.
        revoke(reviews, review.review_id)
      end
    end
  end

  defp take_review(reviews, review, choice, waits) do
    open? = Enum.any?(waits, &(&1.id == review.wait_id))

    Agent.get_and_update(reviews, fn
      {:pending, ^review, match, grant} when open? ->
        next = if choice == :approved, do: {:approved, review.review_id, grant}, else: :idle
        {{:ok, match}, next}

      {:pending, ^review, _, _} ->
        {{:error, :stale_review}, :idle}

      other ->
        {{:error, :stale_review}, other}
    end)
  end

  defp revoke(reviews, id) do
    Agent.update(reviews, fn
      {:approved, ^id, _} -> :idle
      other -> other
    end)
  end

  defp delivery(%{scope: :call, wait_id: id}, turn),
    do: [resume_wait: {turn, id}, timeout: 15_000]

  defp delivery(%{scope: :group}, _turn), do: 15_000

  defp diff(before, after_text) do
    lines = fn text -> String.split(text, ~r/(?<=\n)/, trim: true) end

    List.myers_difference(lines.(before), lines.(after_text))
    |> Enum.flat_map(fn {kind, lines} ->
      prefix = Map.fetch!(%{eq: " ", del: "-", ins: "+"}, kind)
      Enum.map(lines, &(prefix <> &1))
    end)
    |> Enum.join()
  end
end
