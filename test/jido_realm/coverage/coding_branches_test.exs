defmodule Jido.Realm.Coverage.CodingBranchesTest do
  use ExUnit.Case, async: true

  alias Jido.Realm.{Coding, Memory, Plugin, Runner}
  alias Jido.Realm.Coding.Request

  describe "Coding" do
    setup do
      store = start_supervised!(Memory)
      binding = %{target: {Memory, store}, grants: :all}
      %{store: store, context: %{plugin_inputs: %{Plugin => %{runtime: %{binding: binding}}}}}
    end

    test "file_actions lists the file actions in order" do
      assert Coding.file_actions() == [
               Coding.Glob,
               Coding.Grep,
               Coding.Read,
               Coding.Write,
               Coding.Edit
             ]
    end

    test "guest_actions lists the Bash and check actions" do
      assert Coding.guest_actions() == [Coding.Bash, Coding.RunCheck]
    end

    test "paths stops at the entry limit and reports truncation" do
      entries = for i <- 1..600, do: %{path: "f#{i}", type: :file}
      read = fn :list, "." -> {:ok, %{entries: entries}} end

      assert {:ok, paths, true} = Coding.paths(read, ["."])
      assert paths == Enum.map(1..511, &"f#{&1}")
    end

    test "glob rejects a pattern with a parent segment", ctx do
      assert {:error, :invalid_pattern} = Coding.glob(ctx.context, %{pattern: "../*.ex"})
    end

    test "glob matches patterns relative to a scoped directory", ctx do
      assert :ok = Memory.run(ctx.store, :mkdir, "lib", nil)
      assert :ok = Memory.run(ctx.store, :create, "lib/a.ex", "a")
      assert :ok = Memory.run(ctx.store, :create, "top.ex", "top")

      assert {:ok, %{paths: ["lib/a.ex"], truncated: false}} =
               Coding.glob(ctx.context, %{pattern: "*.ex", path: "lib"})
    end

    test "literal grep skips a file that is not text and reports truncation", ctx do
      assert :ok = Memory.run(ctx.store, :create, "binary.dat", <<255, 254>>)
      assert :ok = Memory.run(ctx.store, :create, "text.txt", "needle here")

      assert {:ok,
              %{matches: [%{path: "text.txt", line: 1, text: "needle here"}], truncated: true}} =
               Coding.grep(ctx.context, %{query: "needle"})
    end

    test "read without a path or paths returns :invalid_read_paths", ctx do
      assert {:error, :invalid_read_paths} = Coding.read(ctx.context, %{})
      assert {:error, :invalid_read_paths} = Coding.read(ctx.context, %{paths: []})
    end
  end

  describe "Coding.Request" do
    test "build rejects an empty request ID" do
      assert {:error, :invalid_request_id} = Request.build(:bash, %{command: "true"}, "", %{})
    end

    test "build rejects an unknown kind" do
      assert {:error, :invalid_run_options} = Request.build(:deploy, %{}, "id", %{})
    end

    test "a Bash request rejects an out-of-range timeout" do
      assert {:error, :invalid_run_options} =
               Request.build(:bash, %{command: "true", timeout_ms: 0}, "id", %{})
    end

    test "a Bash request rejects a working directory outside the Realm" do
      assert {:error, :invalid_path} =
               Request.build(:bash, %{command: "true", cwd: "../out"}, "id", %{})
    end

    test "a check request rejects an unregistered check" do
      assert {:error, :unknown_check} = Request.build(:check, %{name: :lint}, "id", %{})
    end

    test "a check request rejects an oversized source reference" do
      params = %{name: :lint, source_ref: String.duplicate("a", 129)}

      assert {:error, :invalid_run_options} =
               Request.build(:check, params, "id", %{lint: %{command: "make lint"}})
    end

    test "a check request rejects a working directory outside the Realm" do
      checks = %{lint: %{command: "make lint", cwd: "../out"}}
      assert {:error, :invalid_path} = Request.build(:check, %{name: :lint}, "id", checks)
    end

    test "a grep request rejects an empty query" do
      assert {:error, :invalid_pattern} = Request.build(:grep, %{query: ""}, "id", %{})
    end

    test "check_entrypoint rejects an oversized source reference" do
      source_ref = String.duplicate("a", 129)

      assert {:error, :invalid_run_options} =
               Request.check_entrypoint(:bash, "check.sh", [], :lint, "id", source_ref)
    end

    test "check_entrypoint returns the runner request error" do
      assert {:error, :unsupported_runtime} =
               Request.check_entrypoint(:cobol, "check.sh", [], :lint, "id", nil)
    end

    test "a grep result ignores output lines that are not matches" do
      {:ok, request} = Request.build(:grep, %{query: "needle"}, "id", %{})

      output =
        Enum.join(
          [
            ~s({"type":"begin","data":{}}),
            ~s({"type":"match","data":{"path":{"text":"./a.txt"},"line_number":3,"lines":{"text":"needle\\n"}}}),
            "not json"
          ],
          "\n"
        )

      result = Map.merge(Runner.result(:succeeded, 0, output), %{id: "id", source_ref: nil})

      assert {:ok,
              %{
                id: "id",
                matches: [%{path: "a.txt", line: 3, text: "needle"}],
                truncated: false,
                source_ref: nil
              }} = Request.result(request, {:ok, result})
    end

    test "a failed grep result returns :invalid_pattern" do
      {:ok, request} = Request.build(:grep, %{query: "needle"}, "id", %{})
      result = Map.put(Runner.result(:failed, 2, "regex parse error"), :id, "id")
      assert {:error, :invalid_pattern} = Request.result(request, {:ok, result})
    end
  end
end
