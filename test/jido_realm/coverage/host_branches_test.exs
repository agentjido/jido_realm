defmodule Jido.Realm.Coverage.HostBranchesTest do
  use ExUnit.Case, async: false

  alias Jido.Realm.Host
  alias Jido.Realm.Host.Error

  @revision String.duplicate("a", 64)

  setup do
    previous = Application.fetch_env(:jido_realm, :profiles)

    Application.put_env(:jido_realm, :profiles, %{
      coverage_memory: %{provider: :memory, policy: :full_access}
    })

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:jido_realm, :profiles, value)
        :error -> Application.delete_env(:jido_realm, :profiles)
      end
    end)

    {:ok, legacy} = Host.open()
    {:ok, profiled} = Host.open(profile: :coverage_memory)

    on_exit(fn ->
      Host.close(legacy)
      Host.close(profiled)
    end)

    %{legacy: legacy, profiled: profiled}
  end

  describe "read/3" do
    test "an empty option list reads the file like read/2", %{legacy: ws} do
      assert :ok = Host.write(ws, "/note.txt", "hello")
      assert {:ok, "hello"} = Host.read(ws, "/note.txt", [])
    end

    test "revision: true on a workspace without a profile is unsupported", %{legacy: ws} do
      assert :ok = Host.write(ws, "/note.txt", "hello")

      assert {:error, %Error{code: :unsupported_capability, operation: :read}} =
               Host.read(ws, "/note.txt", revision: true)
    end

    test "unknown read options are invalid input", %{legacy: ws} do
      assert {:error, %Error{code: :invalid_input, operation: :read}} =
               Host.read(ws, "/note.txt", revision: false)
    end
  end

  describe "write/4" do
    test "an empty option list writes the file like write/3", %{legacy: ws} do
      assert :ok = Host.write(ws, "/note.txt", "hello", [])
      assert {:ok, "hello"} = Host.read(ws, "/note.txt")
    end

    test "expected: on a workspace without a profile is unsupported and leaves the file",
         %{legacy: ws} do
      assert :ok = Host.write(ws, "/note.txt", "before")

      assert {:error, %Error{code: :unsupported_capability, operation: :write}} =
               Host.write(ws, "/note.txt", "after", expected: @revision)

      assert {:ok, "before"} = Host.read(ws, "/note.txt")
    end

    test "a 64-byte revision that is not lowercase hex is invalid input and leaves the file",
         %{profiled: ws} do
      assert :ok = Host.write(ws, "note.txt", "before")

      assert {:error, %Error{code: :invalid_input, operation: :write}} =
               Host.write(ws, "note.txt", "after", expected: String.duplicate("Z", 64))

      assert {:ok, "before"} = Host.read(ws, "note.txt")
    end
  end

  describe "profile-only operations on a workspace without a profile" do
    test "read_chunk is unsupported", %{legacy: ws} do
      assert {:error, %Error{code: :unsupported_capability, operation: :read_chunk}} =
               Host.read_chunk(ws, "/note.txt", 0, 1)
    end

    test "write_stream is unsupported and writes nothing", %{legacy: ws} do
      assert {:error, %Error{code: :unsupported_capability, operation: :write_stream}} =
               Host.write_stream(ws, "/note.txt", ["data"])

      assert {:error, %Error{code: :not_found}} = Host.read(ws, "/note.txt")
    end

    test "move is unsupported and keeps the source", %{legacy: ws} do
      assert :ok = Host.write(ws, "/a.txt", "a")

      assert {:error, %Error{code: :unsupported_capability, operation: :move}} =
               Host.move(ws, "/a.txt", "/b.txt")

      assert {:ok, "a"} = Host.read(ws, "/a.txt")
    end

    test "find is unsupported", %{legacy: ws} do
      assert {:error, %Error{code: :unsupported_capability, operation: :find}} =
               Host.find(ws)
    end

    test "save is unsupported", %{legacy: ws} do
      assert {:error, %Error{code: :unsupported_capability, operation: :save}} = Host.save(ws)
    end

    test "batch is unsupported and runs no step", %{legacy: ws} do
      assert {:error, %Error{code: :unsupported_capability, operation: :batch}} =
               Host.batch(ws, [{:mkdir, "dir"}])

      assert {:ok, []} = Host.list(ws)
    end

    test "cancel is unsupported", %{legacy: ws} do
      assert {:error, %Error{code: :unsupported_capability, operation: :cancel}} =
               Host.cancel(ws, "execution-1")
    end

    test "output is unsupported", %{legacy: ws} do
      assert {:error, %Error{code: :unsupported_capability, operation: :output}} =
               Host.output(ws, "execution-1")
    end

    test "connect is unsupported", %{legacy: ws} do
      assert {:error, %Error{code: :unsupported_capability, operation: :connect}} =
               Host.connect(ws, "execution-1", 8080)
    end

    test "input is unsupported", %{legacy: ws} do
      assert {:error, %Error{code: :unsupported_capability, operation: :input}} =
               Host.input(ws, "execution-1", "bytes")
    end
  end

  describe "invalid input on a profiled workspace" do
    test "write_stream refuses a path outside the root and writes nothing", %{profiled: ws} do
      assert {:error, %Error{code: :invalid_input, operation: :write_stream}} =
               Host.write_stream(ws, "../escape.txt", ["data"])

      assert {:ok, []} = Host.list(ws)
    end

    test "cancel refuses an empty execution ID", %{profiled: ws} do
      assert {:error, %Error{code: :invalid_input, operation: :cancel}} = Host.cancel(ws, "")
    end

    test "output refuses a negative offset", %{profiled: ws} do
      assert {:error, %Error{code: :invalid_input, operation: :output}} =
               Host.output(ws, "execution-1", -1)
    end

    test "run refuses a command that is not an argv list", %{profiled: ws} do
      assert {:error, %Error{code: :invalid_input, operation: :run}} = Host.run(ws, "echo hi")
    end

    test "run refuses an argv entry that is not a string", %{profiled: ws} do
      assert {:error, %Error{code: :invalid_input, operation: :run}} =
               Host.run(ws, ["echo", :not_a_string])
    end
  end

  test "close with options on a workspace without a profile is invalid and keeps it open",
       %{legacy: ws} do
    assert {:error, %Error{code: :invalid_input, operation: :close}} =
             Host.close(ws, timeout_ms: 1_000)

    assert :ok = Host.write(ws, "/still-open.txt", "yes")
    assert {:ok, "yes"} = Host.read(ws, "/still-open.txt")
  end
end
