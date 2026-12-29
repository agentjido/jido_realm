defmodule Jido.Realm.Coverage.SnapshotStoreBranchesTest do
  use ExUnit.Case, async: true

  alias Jido.Realm.Host.{Snapshot, SnapshotStore}
  alias Jido.Realm.TestSupport.AppConfig
  alias Jido.VFS.Capture

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    name = AppConfig.unique("coverage")
    store = Path.join(tmp_dir, "store")
    AppConfig.put(:stores, %{name => store})
    on_exit(fn -> File.chmod(store, 0o700) end)

    %{name: name, store: store, profile: %{policy: :full_access, store: name}}
  end

  defp file(bytes), do: %{type: :file, content: bytes, metadata: %{mode: :regular}}
  defp directory, do: %{type: :directory, metadata: %{}}

  defp digest(bytes), do: :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)

  test "put without a store name reports an unconfigured store" do
    assert {:error, :snapshot_store_unconfigured} =
             SnapshotStore.put(nil, %Capture{entries: %{"a.txt" => file("a")}})
  end

  test "fetch refuses a value that is not a snapshot reference", %{profile: profile} do
    assert {:error, :invalid_snapshot} = SnapshotStore.fetch(profile, %{kind: "other"})
  end

  test "fetch reports an unconfigured store when the reference store has no root" do
    absent = AppConfig.unique("absent")
    {:ok, reference} = Snapshot.new(absent, String.duplicate("a", 64))
    profile = %{policy: :full_access, store: absent}

    assert {:error, :snapshot_store_unconfigured} = SnapshotStore.fetch(profile, reference)
  end

  test "fetch refuses a bundle with a row of unknown shape", %{
    name: name,
    store: store,
    profile: profile
  } do
    bundle = Jason.encode!([["a.txt", "weird"]])
    File.mkdir_p!(store)
    File.write!(Path.join(store, digest(bundle)), bundle)
    {:ok, reference} = Snapshot.new(name, digest(bundle))

    assert {:error, :invalid_snapshot} = SnapshotStore.fetch(profile, reference)
  end

  test "put refuses a path outside the root and writes no bundle", %{name: name, store: store} do
    assert {:error, :invalid_snapshot} =
             SnapshotStore.put(name, %Capture{entries: %{"../escape.txt" => file("x")}})

    refute File.exists?(store)
  end

  test "put refuses an entry of unsupported type", %{name: name, store: store} do
    entries = %{"link" => %{type: :symlink, target: "a.txt", metadata: %{}}}

    assert {:error, :invalid_snapshot} = SnapshotStore.put(name, %Capture{entries: entries})
    refute File.exists?(store)
  end

  test "put refuses more than 10,000 entries as too large", %{name: name, store: store} do
    entries = Map.new(1..10_001, fn index -> {"f#{index}", file("")} end)

    assert {:error, :snapshot_too_large} =
             SnapshotStore.put(name, %Capture{entries: entries})

    refute File.exists?(store)
  end

  test "put refuses an encoded bundle over 24 MiB as too large", %{name: name, store: store} do
    # Long paths make the bundle large while file content stays under the 16 MiB limit.
    directories =
      Enum.scan(1..15, "", fn index, parent ->
        segment = String.duplicate(<<?a + index>>, 250)
        if parent == "", do: segment, else: parent <> "/" <> segment
      end)

    deepest = List.last(directories)
    padding = String.duplicate("f", 4096 - byte_size(deepest) - 1 - 5)

    files =
      Map.new(1..7_000, fn index ->
        {deepest <> "/" <> String.pad_leading("#{index}", 5, "0") <> padding, file("")}
      end)

    entries = Map.merge(files, Map.new(directories, &{&1, directory()}))

    assert {:error, :snapshot_too_large} =
             SnapshotStore.put(name, %Capture{entries: entries})

    refute File.exists?(store)
  end

  test "put reports an unavailable store when the store directory is read-only",
       %{name: name, store: store} do
    File.mkdir_p!(store)
    File.chmod!(store, 0o500)

    assert {:error, {:snapshot_store_unavailable, :eacces}} =
             SnapshotStore.put(name, %Capture{entries: %{"a.txt" => file("a")}})

    assert {:ok, []} = File.ls(store)
  end
end
