defmodule Jido.VFS.CopyFailureTest do
  use ExUnit.Case, async: true
  alias Jido.VFS
  alias Jido.VFS.Errors
  alias JidoVfsTest.CopyCollector, as: Collector

  # Copies run in the calling process, so every destination call has sent its
  # message by the time the copy returns and refute_received needs no wait.

  defmodule Source do
    def read(config, _, _opts), do: config
  end

  defmodule StreamingSource do
    def read_stream(config, _, _), do: config
  end

  defmodule Destination do
    def write(config, path, bytes, opts) do
      send(config.owner, {:write, path, bytes, opts})
      Map.get(config, :write, :ok)
    end
  end

  defmodule MovingDestination do
    def move(config, from, to, opts) do
      send(config.owner, {:move, from, to, opts})
      Map.get(config, :move, :ok)
    end

    def delete(config, path, _opts) do
      send(config.owner, {:delete, path})
      :ok
    end
  end

  defmodule AppendingDestination do
    defdelegate write(config, path, bytes, opts), to: Destination
    defdelegate move(config, from, to, opts), to: MovingDestination
    defdelegate delete(config, path, opts), to: MovingDestination

    def append(config, path, bytes, opts) do
      send(config.owner, {:append, path, bytes, opts})
      Map.get(config, :append, :ok)
    end
  end

  defmodule StreamingDestination do
    defdelegate write(config, path, bytes, opts), to: Destination
    defdelegate move(config, from, to, opts), to: MovingDestination
    defdelegate delete(config, path, opts), to: MovingDestination
    def write_stream(config, _, _), do: config.stream
  end

  @tag :tmp_dir
  test "fallback copies preserve bytes and remove their temporary files", %{tmp_dir: directory} do
    for strategy <- [:stream, :tempfile],
        source <- [{Source, {:ok, "abcdef"}}, {StreamingSource, {:ok, ["abc", "def"]}}] do
      destination = {Destination, %{owner: self()}}

      assert :ok =
               VFS.copy_between_filesystem({source, "from"}, {destination, "to"},
                 copy_between_strategy: strategy,
                 copy_between_temp_dir: directory,
                 chunk_size: 3
               )

      assert_receive {:write, "to", "abcdef", []}
      assert File.ls!(directory) == []
    end
  end

  @tag :tmp_dir
  test "append fallback writes bounded chunks and reports a failed chunk", %{tmp_dir: directory} do
    for strategy <- [:stream, :tempfile] do
      source = {StreamingSource, {:ok, ["abc", "def"]}}
      destination = {AppendingDestination, %{owner: self()}}
      opts = [copy_between_strategy: strategy, copy_between_temp_dir: directory, chunk_size: 3]
      assert :ok = VFS.copy_between_filesystem({source, "from"}, {destination, "to"}, opts)
      assert_receive {:write, target, "", []}
      assert_receive {:append, ^target, "abc", []}
      assert_receive {:append, ^target, "def", []}

      if strategy == :stream do
        assert ".to.jido_vfs_copy_" <> _ = target
        assert_receive {:move, ^target, "to", []}
      else
        assert target == "to"
      end

      assert {:error, %Errors.Unknown.Unknown{}} =
               VFS.copy_between_filesystem(
                 {source, "from"},
                 {{AppendingDestination, %{owner: self(), append: {:error, :full}}}, "to"},
                 opts
               )

      if strategy == :stream do
        assert_receive {:write, staging, "", []}
        assert_receive {:delete, ^staging}
        refute_received {:move, _, _, _}
      end

      assert File.ls!(directory) == []
    end
  end

  @tag :tmp_dir
  test "source failures do not open the destination and always remove temporary files", %{
    tmp_dir: directory
  } do
    for strategy <- [:stream, :tempfile],
        source <- [{Source, {:error, :unavailable}}, {StreamingSource, {:error, :unavailable}}] do
      assert {:error, %Errors.Unknown.Unknown{}} =
               VFS.copy_between_filesystem(
                 {source, "from"},
                 {{Destination, %{owner: self()}}, "to"},
                 copy_between_strategy: strategy,
                 copy_between_temp_dir: directory
               )

      refute_received {:write, _, _, _}
      assert File.ls!(directory) == []
    end
  end

  @tag :tmp_dir
  test "destination failures and collector exceptions identify the failed side", %{
    tmp_dir: directory
  } do
    for strategy <- [:stream, :tempfile],
        destination <- [
          {Destination, %{owner: self(), write: {:error, :full}}},
          {AppendingDestination, %{owner: self(), write: {:error, :full}}},
          {StreamingDestination, %{owner: self(), stream: {:error, :offline}}},
          {StreamingDestination, %{owner: self(), stream: {:ok, %Collector{failure: :raise}}}},
          {StreamingDestination, %{owner: self(), stream: {:ok, %Collector{failure: :throw}}}}
        ] do
      assert {:error, error} =
               VFS.copy_between_filesystem({{Source, {:ok, "data"}}, "from"}, {destination, "to"},
                 copy_between_strategy: strategy,
                 copy_between_temp_dir: directory
               )

      case destination do
        {StreamingDestination, %{stream: {:ok, _}}} ->
          assert %Errors.AdapterError{reason: %{side: :destination}} = error

        _ ->
          assert %Errors.Unknown.Unknown{} = error
      end

      assert File.ls!(directory) == []
    end
  end

  @tag :tmp_dir
  test "an unavailable temporary directory is refused before a copy starts", %{tmp_dir: directory} do
    file = Path.join(directory, "file")
    File.write!(file, "occupied")

    assert {:error,
            %Errors.AdapterError{
              reason: %{reason: {:temp_dir_unavailable, ^file, filesystem_reason}}
            }} =
             VFS.copy_between_filesystem(
               {{Source, {:ok, "data"}}, "from"},
               {{Destination, %{owner: self()}}, "to"},
               copy_between_temp_dir: file
             )

    assert filesystem_reason in [:eexist, :enotdir]
    assert File.read!(file) == "occupied"
    refute_received {:write, _, _, _}
  end

  @tag :tmp_dir
  test "lazy source exceptions close the temporary file and retain error evidence", %{
    tmp_dir: directory
  } do
    for failure <- [:raise, :throw] do
      chunks =
        Stream.map(["data"], fn _ ->
          case failure do
            :raise -> raise "read failed"
            :throw -> throw(:read_failed)
          end
        end)

      assert {:error, %Errors.AdapterError{reason: %{side: :source}}} =
               VFS.copy_between_filesystem(
                 {{StreamingSource, {:ok, chunks}}, "from"},
                 {{Destination, %{owner: self()}}, "to"},
                 copy_between_temp_dir: directory
               )

      assert File.ls!(directory) == []
    end
  end

  test "a stream copy names the source when the lazy source fails" do
    for failure <- [:raise, :throw],
        destination <- [
          {Destination, %{owner: self()}},
          {AppendingDestination, %{owner: self()}},
          {StreamingDestination, %{owner: self(), stream: {:ok, %Collector{}}}}
        ] do
      chunks =
        Stream.map(["data"], fn _ ->
          case failure do
            :raise -> raise "read failed"
            :throw -> throw(:read_failed)
          end
        end)

      assert {:error, %Errors.AdapterError{reason: %{side: :source, path: "from"}}} =
               VFS.copy_between_filesystem(
                 {{StreamingSource, {:ok, chunks}}, "from"},
                 {destination, "to"},
                 copy_between_strategy: :stream
               )

      refute_received {:write, "to", _, _}
      refute_received {:append, "to", _, _}
      refute_received {:move, _, _, _}
    end
  end

  @tag :tmp_dir
  test "a failed stream copy leaves an existing destination unchanged", %{tmp_dir: directory} do
    in_memory = VFS.Adapter.InMemory.configure(name: :"stream_copy_#{System.unique_integer()}")
    start_supervised!({VFS.Adapter.InMemory, in_memory})

    for destination <- [VFS.Adapter.Local.configure(prefix: directory), in_memory] do
      :ok = VFS.write(destination, "dir/to.txt", "old")

      failing =
        Stream.map(["new-", "bytes"], fn
          "bytes" -> raise "read failed"
          chunk -> chunk
        end)

      assert {:error, %Errors.AdapterError{reason: %{side: :source}}} =
               VFS.copy_between_filesystem(
                 {{StreamingSource, {:ok, failing}}, "from"},
                 {destination, "dir/to.txt"},
                 copy_between_strategy: :stream,
                 chunk_size: 4
               )

      assert {:ok, "old"} = VFS.read(destination, "dir/to.txt")
      assert {:ok, [%{name: "to.txt"}]} = VFS.list_contents(destination, "dir")

      assert :ok =
               VFS.copy_between_filesystem(
                 {{StreamingSource, {:ok, ["new-", "bytes"]}}, "from"},
                 {destination, "dir/to.txt"},
                 copy_between_strategy: :stream,
                 chunk_size: 4
               )

      assert {:ok, "new-bytes"} = VFS.read(destination, "dir/to.txt")
      assert {:ok, [%{name: "to.txt"}]} = VFS.list_contents(destination, "dir")
    end
  end
end
