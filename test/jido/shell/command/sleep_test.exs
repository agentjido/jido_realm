defmodule Jido.Shell.Command.SleepTest do
  use Jido.Shell.Case, async: true

  alias Jido.Shell.Command.Sleep
  alias Jido.Shell.ShellSession.State

  setup do
    {:ok, state} = State.new(%{id: "test", workspace_id: "test"})
    {:ok, state: state}
  end

  describe "run/3" do
    test "sleeps for the default 1 second and reports progress", %{state: state} do
      start = System.monotonic_time(:millisecond)

      {result, events} =
        capture_events(fn emit ->
          Sleep.run(state, %{args: []}, emit)
        end)

      assert System.monotonic_time(:millisecond) - start >= 900
      assert {:ok, nil} = result

      assert events == [
               {:output, "Sleeping for 1 seconds...\n"},
               {:output, "1...\n"},
               {:output, "Done!\n"}
             ]
    end

    test "sleeps for the specified seconds", %{state: state} do
      {result, events} =
        capture_events(fn emit ->
          Sleep.run(state, %{args: ["0"]}, emit)
        end)

      assert {:ok, nil} = result
      assert events == [{:output, "Sleeping for 0 seconds...\n"}, {:output, "Done!\n"}]
    end

    test "returns validation error for invalid numeric input", %{state: state} do
      assert {:error, %Jido.Shell.Error{code: {:validation, :invalid_args}}} =
               Sleep.run(state, %{args: ["not-a-number"]}, fn _ -> :ok end)
    end

    test "returns validation error for out-of-range seconds", %{state: state} do
      assert {:error, %Jido.Shell.Error{code: {:validation, :invalid_args}}} =
               Sleep.run(state, %{args: ["999999"]}, fn _ -> :ok end)
    end
  end

  describe "metadata" do
    test "has correct name" do
      assert Sleep.name() == "sleep"
    end

    test "has summary" do
      assert Sleep.summary() == "Sleep for a duration"
    end

    test "has schema" do
      assert Sleep.schema()
    end
  end

  defp capture_events(fun) do
    emit = fn event ->
      send(self(), {:event, event})
      :ok
    end

    result = fun.(emit)

    {result, receive_all_events([])}
  end

  defp receive_all_events(acc) do
    receive do
      {:event, event} -> receive_all_events([event | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
