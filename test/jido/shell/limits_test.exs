defmodule Jido.Shell.LimitsTest do
  use ExUnit.Case, async: true

  alias Jido.Shell.Limits

  doctest Limits

  test "nested limits take precedence over top-level values in maps and keyword lists" do
    assert %Limits{max_runtime_ms: 75, max_output_bytes: 64} =
             Limits.from_context(
               limits: [max_runtime_ms: 75],
               max_runtime_ms: 10,
               max_output_bytes: "64"
             )

    assert %Limits{max_runtime_ms: 250, max_output_bytes: 1024} =
             Limits.from_context(%{
               "limits" => %{"max_runtime_ms" => "250", "max_output_bytes" => 1024},
               "max_output_bytes" => 1
             })
  end

  test "non-positive, malformed, and missing values mean no limit" do
    for context <- [
          %{},
          [],
          %{limits: :invalid},
          %{limits: %{max_runtime_ms: "bad", max_output_bytes: -1}},
          %{limits: %{max_runtime_ms: 0, max_output_bytes: "0"}},
          %{max_runtime_ms: "12ms", max_output_bytes: 1.5},
          [{"limits", "bad"}]
        ] do
      assert Limits.from_context(context) == %Limits{}
    end
  end
end
