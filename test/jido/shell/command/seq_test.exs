defmodule Jido.Shell.Command.SeqTest do
  use Jido.Shell.Case, async: true

  alias Jido.Shell.Command.Seq
  alias Jido.Shell.ShellSession.State

  setup do
    {:ok, state} = State.new(%{id: "test", workspace_id: "test"})
    {:ok, state: state}
  end

  describe "run/3" do
    test "prints ten numbers 100 ms apart by default", %{state: state} do
      start = System.monotonic_time(:millisecond)

      events =
        capture_events(fn emit ->
          Seq.run(state, %{args: []}, emit)
        end)

      assert System.monotonic_time(:millisecond) - start >= 900
      assert events == Enum.map(1..10, &{:output, "#{&1}\n"})
    end

    test "prints a custom count with the default delay", %{state: state} do
      start = System.monotonic_time(:millisecond)

      events =
        capture_events(fn emit ->
          Seq.run(state, %{args: ["1"]}, emit)
        end)

      assert System.monotonic_time(:millisecond) - start >= 100
      assert events == [{:output, "1\n"}]
    end

    test "respects a custom delay", %{state: state} do
      start = System.monotonic_time(:millisecond)

      events =
        capture_events(fn emit ->
          Seq.run(state, %{args: ["3", "50"]}, emit)
        end)

      assert System.monotonic_time(:millisecond) - start >= 100
      assert length(events) == 3
    end

    test "returns the count and works with zero delay", %{state: state} do
      parent = self()
      assert {:ok, 2} = Seq.run(state, %{args: ["2", "0"]}, &send(parent, {:event, &1}))
      assert_received {:event, {:output, "1\n"}}
      assert_received {:event, {:output, "2\n"}}
    end

    test "returns validation error for invalid count", %{state: state} do
      assert {:error, %Jido.Shell.Error{code: {:validation, :invalid_args}}} =
               Seq.run(state, %{args: ["abc", "0"]}, fn _ -> :ok end)
    end

    test "returns validation error for invalid delay", %{state: state} do
      assert {:error, %Jido.Shell.Error{code: {:validation, :invalid_args}}} =
               Seq.run(state, %{args: ["2", "-1"]}, fn _ -> :ok end)
    end
  end

  describe "metadata" do
    test "has correct name" do
      assert Seq.name() == "seq"
    end

    test "has summary" do
      assert Seq.summary() == "Print sequence of numbers"
    end

    test "has schema" do
      assert Seq.schema()
    end
  end

  defp capture_events(fun) do
    emit = fn event ->
      send(self(), {:event, event})
      :ok
    end

    fun.(emit)

    receive_all_events([])
  end

  defp receive_all_events(acc) do
    receive do
      {:event, event} -> receive_all_events([event | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
