defmodule Jido.Realm.Coverage.RunnerBranchesTest do
  use ExUnit.Case, async: true

  alias Jido.Realm.{Local, Runner}

  test "request rejects options that are not a list" do
    assert Runner.request(:lua, "main.lua", %{cwd: "."}) == {:error, :invalid_run_options}
  end

  test "request rejects an unknown runtime name" do
    assert Runner.request(:cobol, "main.lua", []) == {:error, :unsupported_runtime}
    assert Runner.request("cobol", "main.lua", []) == {:error, :unsupported_runtime}
  end

  test "request rejects inputs that are not a list" do
    assert Runner.request(:lua, "main.lua", inputs: "data.txt") ==
             {:error, :invalid_run_options}
  end

  test "request rejects outputs that are not a list" do
    assert Runner.request(:lua, "main.lua", outputs: "out.txt") ==
             {:error, :invalid_run_options}
  end

  test "request rejects args that are not a list" do
    assert Runner.request(:lua, "main.lua", args: "--verbose") ==
             {:error, :invalid_run_options}
  end

  test "validate_path rejects a value that is not a string" do
    assert Runner.validate_path(:main) == {:error, :invalid_path}
    assert Runner.validate_path(nil) == {:error, :invalid_path}
  end

  @tag :tmp_dir
  test "execute refuses declared outputs without the write grant", %{tmp_dir: root} do
    File.write!(Path.join(root, "main.lua"), ~s|realm.write("out.txt", "x")|)
    {:ok, request} = Runner.request(:lua, "main.lua", outputs: ["out.txt"])

    assert Runner.execute({Runner.Lua, {Local, root}}, request, [:read]) ==
             {:error, :permission_denied}

    refute File.exists?(Path.join(root, "out.txt"))
  end

  @tag :tmp_dir
  test "revision passes through a read error other than not_found", %{tmp_dir: root} do
    File.mkdir_p!(Path.join(root, "reports"))

    assert Runner.revision({Local, root}, "reports") == {:error, :not_a_file}
  end
end
