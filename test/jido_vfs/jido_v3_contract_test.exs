defmodule Jido.VFS.JidoV3ContractTest do
  use ExUnit.Case, async: true

  @guide Path.expand("../../docs/guides/vfs/jido-agent-integration.md", __DIR__)

  @tag :tmp_dir
  test "the guide's Action wrapper runs with core Jido and VFS", %{tmp_dir: directory} do
    [_, example] =
      Regex.run(~r/```elixir\n(defmodule MyApp.Actions.ReadFile.*?)```/s, File.read!(@guide))

    Code.compile_string(example)
    filesystem = Jido.VFS.Adapter.Local.configure(prefix: directory)
    assert :ok = Jido.VFS.write(filesystem, "input.txt", "v3 bytes")

    assert {:ok, %{path: "input.txt", contents: "v3 bytes"}} =
             Jido.Exec.run(MyApp.Actions.ReadFile, %{path: "input.txt"}, %{
               filesystem: filesystem
             })

    assert {:error, _} =
             Jido.Exec.run(MyApp.Actions.ReadFile, %{path: 123}, %{filesystem: filesystem})
  end
end
