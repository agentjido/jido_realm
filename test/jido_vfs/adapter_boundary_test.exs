defmodule Jido.VFS.AdapterBoundaryTest do
  use ExUnit.Case, async: true
  alias Jido.VFS
  alias Jido.VFS.Errors

  defmodule Adapter do
    def configure(opts) do
      case opts[:result] do
        :raise -> raise "configuration failed"
        result -> result
      end
    end

    def versioning_module, do: __MODULE__
    def revisions(config, _, _), do: {:ok, config}
    def read_revision(_, _, _, _), do: {:ok, "bytes"}
  end

  defmodule InvalidVersioning do
    def versioning_module, do: :not_a_versioning_module
    def unsupported_operations, do: :invalid
  end

  defmodule FailedVersioning do
    def versioning_module, do: raise("unavailable")
    def unsupported_operations, do: raise("unavailable")
  end

  test "configuration failures become typed errors and the raising API preserves them" do
    for result <- [:raise, :invalid, {:error, :offline}, {:error, :unsupported}] do
      assert {:error, error} = VFS.safe_configure(Adapter, result: result)
      assert is_exception(error)
      assert_raise error.__struct__, fn -> VFS.configure!(Adapter, result: result) end
    end

    assert {:ok, {Adapter, %{}}} = VFS.safe_configure(Adapter, result: {Adapter, %{}})
    assert {:error, %Errors.AdapterError{}} = VFS.safe_configure("invalid", [])
    assert {:error, %Errors.UnsupportedOperation{}} = VFS.safe_configure(MissingAdapter)
  end

  test "capability queries cover each public operation without calling the adapter" do
    fs = VFS.Adapter.InMemory.configure(name: :capability_probe)

    for operation <- [
          :capture,
          :apply_edits,
          :replace,
          :write,
          :write_stream,
          :read,
          :read_stream,
          :delete,
          :move,
          :copy,
          :copy_between,
          :file_exists,
          :list_contents,
          :create_directory,
          :delete_directory,
          :clear,
          :set_visibility,
          :visibility,
          :stat,
          :access,
          :append,
          :truncate,
          :utime,
          :commit,
          :revisions,
          :read_revision,
          :rollback
        ] do
      assert is_boolean(VFS.supports?(fs, operation))
    end

    refute VFS.supports?({"invalid", %{}}, :read)

    for adapter <- [InvalidVersioning, FailedVersioning] do
      refute VFS.supports?({adapter, %{}}, :commit)
      assert {:error, %Errors.UnsupportedOperation{}} = VFS.commit({adapter, %{}})
      assert {:error, %Errors.UnsupportedOperation{}} = VFS.rollback({adapter, %{}}, "revision")
    end

    assert {:error, %Errors.UnsupportedOperation{}} = VFS.apply_edits({Adapter, %{}}, :token, [])

    assert {:error, %Errors.UnsupportedOperation{}} =
             VFS.replace({Adapter, %{}}, :token, %VFS.Capture{entries: %{}})
  end

  test "revision metadata has a common shape and preserves valid dates" do
    existing = %VFS.Revision{
      sha: "existing",
      author_name: "name",
      author_email: "email",
      message: "message",
      timestamp: ~U[2024-01-01 00:00:00Z]
    }

    revisions = [
      existing,
      %{revision: 123, timestamp: 0},
      %{sha: "sha", timestamp: ~U[2025-01-01 00:00:00Z]}
    ]

    assert {:ok, [^existing, numeric, dated]} = VFS.revisions({Adapter, revisions})

    assert numeric.sha == "123"
    assert numeric.timestamp == ~U[1970-01-01 00:00:00Z]
    assert dated.timestamp == ~U[2025-01-01 00:00:00Z]
    assert {:error, %Errors.PathTraversal{}} = VFS.revisions({Adapter, []}, "../escape")

    assert {:error, %Errors.PathTraversal{}} =
             VFS.read_revision({Adapter, []}, "../escape", "revision")
  end

  defmodule PartialAdapter do
    # Implements read/3 only, and reports it as unsupported.
    def read(_config, _path, _opts), do: {:error, :unsupported}
  end

  defmodule OptionsAdapter do
    # Reports the options each callback receives.
    def read(owner, path, opts), do: report(owner, {:read, path, opts}, {:ok, "bytes"})
    def delete(owner, path, opts), do: report(owner, {:delete, path, opts}, :ok)

    def file_exists(owner, path, opts),
      do: report(owner, {:file_exists, path, opts}, {:ok, :exists})

    def list_contents(owner, path, opts),
      do: report(owner, {:list_contents, path, opts}, {:ok, []})

    defp report(owner, message, result) do
      send(owner, message)
      result
    end
  end

  @tag :tmp_dir
  test "read, delete, file_exists, list_contents and copy reads forward their options", %{
    tmp_dir: dir
  } do
    filesystem = {OptionsAdapter, self()}
    opts = [marker: :forwarded]

    assert {:ok, "bytes"} = VFS.read(filesystem, "a.txt", opts)
    assert_receive {:read, "a.txt", ^opts}
    assert :ok = VFS.delete(filesystem, "a.txt", opts)
    assert_receive {:delete, "a.txt", ^opts}
    assert {:ok, :exists} = VFS.file_exists(filesystem, "a.txt", opts)
    assert_receive {:file_exists, "a.txt", ^opts}
    assert {:ok, []} = VFS.list_contents(filesystem, "dir", opts)
    assert_receive {:list_contents, "dir", ^opts}

    destination = VFS.Adapter.Local.configure(prefix: dir)

    for strategy <- [:stream, :tempfile] do
      assert :ok =
               VFS.copy_between_filesystem({filesystem, "a.txt"}, {destination, "b.txt"},
                 copy_between_strategy: strategy,
                 copy_between_temp_dir: dir,
                 chunk_size: 2,
                 marker: :forwarded
               )

      assert_receive {:read, "a.txt", ^opts}
      assert {:ok, "bytes"} = VFS.read(destination, "b.txt")
    end
  end

  test "unsupported operations name the real operation and adapter" do
    filesystem = {PartialAdapter, %{}}

    assert {:error, %Errors.UnsupportedOperation{operation: :write, adapter: PartialAdapter}} =
             VFS.write(filesystem, "a.txt", "x")

    assert {:error,
            %Errors.UnsupportedOperation{operation: :list_contents, adapter: PartialAdapter}} =
             VFS.list_contents(filesystem, ".")

    assert {:error, %Errors.UnsupportedOperation{operation: :read, adapter: PartialAdapter}} =
             VFS.read(filesystem, "a.txt")
  end

  @tag :tmp_dir
  test "a native copy between different adapters names the source adapter", %{tmp_dir: dir} do
    source = VFS.Adapter.Local.configure(prefix: dir)
    destination = VFS.Adapter.InMemory.configure(name: :"native_copy_#{System.unique_integer()}")
    start_supervised!({VFS.Adapter.InMemory, destination})
    :ok = VFS.write(source, "a.txt", "x")

    assert {:error,
            %Errors.UnsupportedOperation{
              operation: :copy_between,
              adapter: VFS.Adapter.Local
            }} =
             VFS.copy_between_filesystem({source, "a.txt"}, {destination, "b.txt"},
               copy_between_strategy: :native
             )
  end

  test "revisions keep an ISO 8601 timestamp instead of replacing it" do
    revisions = [%{sha: "iso", timestamp: "2025-02-03T04:05:06Z"}]

    assert {:ok, [%VFS.Revision{sha: "iso", timestamp: ~U[2025-02-03 04:05:06Z]}]} =
             VFS.revisions({Adapter, revisions})
  end

  test "revisions refuse malformed entries instead of inventing a sha or a date" do
    valid = %{sha: "valid", timestamp: 0}

    for malformed <- [
          :legacy,
          %{id: "no-sha", timestamp: 0},
          %{sha: nil, timestamp: 0},
          %{sha: "no-date"},
          %{sha: "bad-date", timestamp: "yesterday"}
        ] do
      assert {:error,
              %Errors.AdapterError{
                adapter: Adapter,
                reason: %{operation: :revisions, reason: {:malformed_revision, ^malformed}}
              }} = VFS.revisions({Adapter, [valid, malformed]})
    end
  end
end
