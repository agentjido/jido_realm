defmodule Jido.Realm.Examples.RevisionApproval.Script do
  @moduledoc "Offline model. Send this request's actual tool results to the test."
  @behaviour Jido.AI.InferenceClient

  @impl true
  def generate_text(model, context, _options) do
    current = context.messages |> Enum.reverse() |> Enum.take_while(&(&1.role != :user))

    results =
      for %{role: :tool} = msg <- current,
          into: %{},
          do: {msg.tool_call_id, msg.metadata.tool_output}

    send(__MODULE__, {:model, results})

    {message, reason} =
      case results do
        %{"guide" => _} ->
          done("Read the guide.")

        %{"replace" => %{"error" => %{"type" => "tool_review_denied"}}} ->
          call("guide", "read_source", %{path: "guide.txt"})

        %{"replace" => %{"status" => "conflict"}} ->
          done("The file changed. Read and review it again.")

        %{"replace" => _} ->
          done("Edit complete.")

        %{"inspect" => file} ->
          call("replace", "edit_source", %{
            path: file["path"],
            revision: file["revision"],
            content: String.replace(file["content"], "do: 41", "do: 42")
          })

        _ ->
          call("inspect", "read_source", %{path: "answer.ex"})
      end

    {:ok,
     %ReqLLM.Response{
       id: Jido.Id.uuid7(),
       model: model,
       context: context,
       message: message,
       finish_reason: reason,
       usage: %{input_tokens: 10, output_tokens: 5, total_tokens: 15, total_cost: 0.0}
     }}
  end

  defp done(text), do: {ReqLLM.Context.assistant(text), :stop}

  defp call(id, name, args) do
    call = ReqLLM.ToolCall.new(id, name, JSON.encode!(args))
    {ReqLLM.Context.assistant("", tool_calls: [call]), :tool_calls}
  end

  @impl true
  def evaluation_models, do: []

  for {name, arity} <- Jido.AI.InferenceClient.behaviour_info(:callbacks),
      {name, arity} not in [generate_text: 3, evaluation_models: 0] do
    @impl true
    def unquote(name)(unquote_splicing(Macro.generate_arguments(arity, __MODULE__))),
      do: {:error, :not_supported}
  end
end
