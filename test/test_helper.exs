# Keep test repositories independent of host commit-signing settings.
git_config_index = String.to_integer(System.get_env("GIT_CONFIG_COUNT", "0"))
System.put_env("GIT_CONFIG_KEY_#{git_config_index}", "commit.gpgsign")
System.put_env("GIT_CONFIG_VALUE_#{git_config_index}", "false")
System.put_env("GIT_CONFIG_COUNT", Integer.to_string(git_config_index + 1))

# Plumbline requires Elixir 1.20. On older versions, skip the API contracts.
unless Code.ensure_loaded?(Plumbline.APICase) do
  defmodule Plumbline.APICase do
    @moduledoc false
    defmacro __using__(opts) do
      quote do
        use ExUnit.Case, unquote(opts)
        import Plumbline.APICase
        @moduletag skip: "Plumbline requires Elixir 1.20"
        test "public API contract", do: :ok
      end
    end

    defmacro public_api(_module, _contract), do: nil
    defmacro internal(_module), do: nil
  end
end

# Prefer MinIO. Without its binary, the VFS S3 tests use an in-process fake S3
# and the Realm S3 examples skip.
minio_available? =
  try do
    # Capture stdio to suppress minio's JSON output
    ExUnit.CaptureIO.capture_io(fn ->
      {:ok, _} = Jido.Realm.TestSupport.Minio.start_link()
      :ok = Jido.Realm.TestSupport.Minio.wait_for_ready()
      Jido.Realm.TestSupport.Minio.initialize_bucket("default")
    end)

    true
  rescue
    RuntimeError -> false
  end

# Check if git is configured properly for tests
git_available? =
  case System.cmd("git", ["config", "user.name"], stderr_to_stdout: true) do
    {name, 0} when byte_size(name) > 0 -> true
    _ -> false
  end

unless minio_available? do
  :ok = JidoVfsTest.FakeS3.start()
  Application.put_env(:jido_realm, :test_minio_config, JidoVfsTest.FakeS3.config())
  {:ok, _} = Jido.Realm.TestSupport.Minio.initialize_bucket("default")
end

# Expose probe results to test modules for deterministic compile-time tagging.
Application.put_env(:jido_realm, :minio_available, minio_available?)
Application.put_env(:jido_realm, :git_available, git_available?)

# Build exclusion list
excludes = [
  :integration,
  :sprite,
  :sprites,
  :requires_cli,
  :flaky,
  :ssh_integration,
  :apple_container,
  :browser,
  :docker,
  :live_sprite,
  :lmstudio
]

excludes = if git_available?, do: excludes, else: [:git | excludes]

# Mimic replaces a module for every process, so copy before any test runs.
Mimic.copy(Bash.Session)
Mimic.copy(Jido.Shell.ShellSessionServer)
Mimic.copy(Jido.Shell.Transport.IEx)

# Events from busy async tests can take longer than the 100 ms default.
:ok = JidoVfsTest.SpriteFakeClient.start_checkpoint_table()
ExUnit.start(exclude: excludes, assert_receive_timeout: 1_000)
