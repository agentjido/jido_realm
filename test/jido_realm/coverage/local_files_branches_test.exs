defmodule Jido.Realm.Coverage.LocalFilesBranchesTest do
  use ExUnit.Case, async: true

  alias Jido.Realm.{Local, Tree}

  @moduletag :tmp_dir

  defp write!(root, path, bytes) do
    file = Path.join(root, path)
    File.mkdir_p!(Path.dirname(file))
    File.write!(file, bytes)
    file
  end

  defp restore_mode_on_exit(path, mode) do
    on_exit(fn -> File.chmod(path, mode) end)
  end

  test "rename removes the new link and reports permission_denied when the source cannot be unlinked",
       %{tmp_dir: root} do
    source = write!(root, "locked/report.txt", "draft")
    File.mkdir_p!(Path.join(root, "open"))
    locked = Path.join(root, "locked")
    File.chmod!(locked, 0o555)
    restore_mode_on_exit(locked, 0o755)

    assert Local.run(root, :rename, "locked/report.txt", "open/report.txt") ==
             {:error, :permission_denied}

    assert File.read!(source) == "draft"
    refute File.exists?(Path.join(root, "open/report.txt"))
  end

  test "search skips a regular file that cannot be read", %{tmp_dir: root} do
    write!(root, "a.txt", "needle")
    secret = write!(root, "b.txt", "needle")
    File.chmod!(secret, 0o000)
    restore_mode_on_exit(secret, 0o644)

    assert Local.run(root, :search, ".", {"needle", 10}) ==
             {:ok, %{matches: ["a.txt"], limit: 10, truncated: false}}
  end

  test "search skips a subdirectory that cannot be listed", %{tmp_dir: root} do
    write!(root, "visible/a.txt", "needle")
    write!(root, "sealed/b.txt", "needle")
    sealed = Path.join(root, "sealed")
    File.chmod!(sealed, 0o000)
    restore_mode_on_exit(sealed, 0o755)

    assert Local.run(root, :search, ".", {"needle", 10}) ==
             {:ok, %{matches: ["visible/a.txt"], limit: 10, truncated: false}}
  end

  test "read_coding rejects a file over the coding limit", %{tmp_dir: root} do
    write!(root, "big.txt", :binary.copy("a", Tree.coding_limit() + 1))

    assert Local.run(root, :read_coding, "big.txt", nil) == {:error, :input_limit}
  end

  test "read_coding reports a missing file as not_found", %{tmp_dir: root} do
    assert Local.run(root, :read_coding, "missing.txt", nil) == {:error, :not_found}
  end

  test "an unknown operation is unsupported", %{tmp_dir: root} do
    write!(root, "a.txt", "text")

    assert Local.run(root, :truncate, "a.txt", nil) == {:error, :unsupported_file_operation}
  end

  test "edit_revision of a missing file reports not_found without creating it",
       %{tmp_dir: root} do
    assert Local.run(root, :edit_revision, "missing.txt", {"revision", "new"}) ==
             {:error, :not_found}

    refute File.exists?(Path.join(root, "missing.txt"))
  end

  test "list rejects a directory symlink as an invalid path", %{tmp_dir: root} do
    write!(root, "real/a.txt", "text")
    File.ln_s!(Path.join(root, "real"), Path.join(root, "alias"))

    assert Local.run(root, :list, "alias", nil) == {:error, :invalid_path}
  end

  test "list of a regular file reports not_a_file", %{tmp_dir: root} do
    write!(root, "a.txt", "text")

    assert Local.run(root, :list, "a.txt", nil) == {:error, :not_a_file}
  end

  test "list of a missing directory reports not_found", %{tmp_dir: root} do
    assert Local.run(root, :list, "missing", nil) == {:error, :not_found}
  end
end
