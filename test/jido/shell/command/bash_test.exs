defmodule Jido.Shell.Command.BashTest do
  use Jido.Shell.Case, async: true

  alias Jido.Shell.Command.Bash
  alias Jido.Shell.ShellSession
  alias Jido.Shell.ShellSession.State
  alias Jido.Shell.ShellSessionServer
  alias Jido.Shell.VFS

  setup do
    VFS.init()
    workspace_id = "bash_ws_#{System.unique_integer([:positive])}"
    fs_name = "bash_fs_#{System.unique_integer([:positive])}"

    start_supervised!(
      {Jido.VFS.Adapter.InMemory,
       {Jido.VFS.Adapter.InMemory, %Jido.VFS.Adapter.InMemory.Config{name: fs_name}}}
    )

    :ok = VFS.mount(workspace_id, "/", Jido.VFS.Adapter.InMemory, name: fs_name)

    {:ok, state} = State.new(%{id: "test", workspace_id: workspace_id, cwd: "/"})

    on_exit(fn ->
      VFS.unmount(workspace_id, "/")
    end)

    {:ok, state: state, workspace_id: workspace_id}
  end

  describe "name/0" do
    test "returns bash" do
      assert Bash.name() == "bash"
    end
  end

  describe "summary/0" do
    test "returns a description" do
      assert is_binary(Bash.summary())
    end
  end

  describe "schema/0" do
    test "returns a Zoi schema" do
      schema = Bash.schema()
      assert {:ok, %{args: []}} = Zoi.parse(schema, %{})
      assert {:ok, %{args: ["-c", "echo hi"]}} = Zoi.parse(schema, %{args: ["-c", "echo hi"]})
    end
  end

  describe "run/3" do
    test "runs inline script with state updates", %{state: state} do
      script = "mkdir docs; cd docs; write hello.txt hello; cat hello.txt"

      {result, events} =
        capture_events(fn emit ->
          Bash.run(state, %{args: ["-c", script]}, emit)
        end)

      assert {:ok, {:state_update, %{cwd: "/docs"}}} = result
      assert {:output, "wrote 5 bytes to /docs/hello.txt\n"} in events
      assert {:output, "hello"} in events
    end

    test "runs script from vfs file", %{state: state, workspace_id: workspace_id} do
      :ok = VFS.mkdir(workspace_id, "/scripts")

      :ok =
        VFS.write_file(
          workspace_id,
          "/scripts/setup.sh",
          """
          mkdir data
          write data/a.txt alpha
          ls data
          """
        )

      {result, events} =
        capture_events(fn emit ->
          Bash.run(state, %{args: ["/scripts/setup.sh"]}, emit)
        end)

      assert {:ok, nil} = result
      assert {:output, "wrote 5 bytes to /data/a.txt\n"} in events
      assert {:output, "a.txt\n"} in events
    end

    test "resolves a relative script path against the session cwd", %{
      state: state,
      workspace_id: workspace_id
    } do
      :ok = VFS.mkdir(workspace_id, "/scripts")
      :ok = VFS.write_file(workspace_id, "/scripts/hi.sh", "echo from relative")

      {result, events} =
        capture_events(fn emit ->
          Bash.run(%{state | cwd: "/scripts"}, %{args: ["../scripts/./hi.sh"]}, emit)
        end)

      assert {:ok, nil} = result
      assert {:output, "from relative\n"} in events
    end

    test "rejects malformed invocations with the usage message", %{state: state} do
      for args <- [[], ["-c"], ["-c", "echo a", "echo b"], ["one.sh", "two.sh"]] do
        assert {:error,
                %Jido.Shell.Error{
                  code: {:validation, :invalid_args},
                  context: %{
                    command: "bash",
                    zoi_errors: [%{message: "usage: bash -c \"<script>\" | bash <file>"}]
                  }
                }} = Bash.run(state, %{args: args}, fn _event -> flunk("no output expected") end),
               "expected a usage error for #{inspect(args)}"
      end
    end

    test "returns error when script file does not exist", %{state: state} do
      result = Bash.run(state, %{args: ["/scripts/missing.sh"]}, fn _event -> :ok end)

      assert {:error, %Jido.Shell.Error{code: {:vfs, :not_found}}} = result
    end

    test "runs Bash loops and keeps quoted arguments intact", %{
      state: state,
      workspace_id: workspace_id
    } do
      script = ~S|for i in 1 2; do write "/f$i.txt" "v  $i"; done; cat /f2.txt|

      {result, events} =
        capture_events(fn emit -> Bash.run(state, %{args: ["-c", script]}, emit) end)

      assert {:ok, nil} = result
      assert {:output, "v  2"} in events
      assert {:ok, "v  1"} = VFS.read_file(workspace_id, "/f1.txt")
    end

    test "blocks external commands, and the exit status decides the result", %{state: state} do
      {result, events} =
        capture_events(fn emit ->
          Bash.run(state, %{args: ["-c", "echo ok; uname -a"]}, emit)
        end)

      assert {:output, "ok\n"} in events
      assert {:output_stderr, "bash: uname: restricted\n"} in events
      assert {:error, %Jido.Shell.Error{code: {:command, :exit_code}}} = result

      assert {{:ok, nil}, _events} =
               capture_events(fn emit ->
                 Bash.run(state, %{args: ["-c", "uname -a || echo fallback"]}, emit)
               end)
    end

    test "blocks network commands by default in sandbox mode", %{state: state} do
      {result, _events} =
        capture_events(fn emit ->
          Bash.run(state, %{args: ["-c", "curl https://example.com"]}, emit)
        end)

      assert {:error, %Jido.Shell.Error{code: {:shell, :network_blocked}, message: message}} =
               result

      assert message =~ "denied by default"
    end

    test "allows network command checks through per-execution context", %{state: state} do
      state = %{state | meta: %{execution_context: %{network: %{allow_domains: ["example.com"]}}}}

      {result, events} =
        capture_events(fn emit ->
          Bash.run(state, %{args: ["-c", "curl https://example.com"]}, emit)
        end)

      # The policy allows the call; it then fails because no command implements curl.
      assert {:output_stderr, "unknown_command\n"} in events
      assert {:error, %Jido.Shell.Error{code: {:command, :exit_code}}} = result
    end

    test "enforces the network policy after expansion and stops the script", %{
      state: state,
      workspace_id: workspace_id
    } do
      for script <- [
            ~S|c=curl; $c https://example.com; write /after.txt x|,
            ~S[curl https://example.com || true; write /after.txt x],
            ~S|(curl https://example.com); write /after.txt x|,
            ~S[curl https://example.com | cat; write /after.txt x],
            ~S|x=$(curl https://example.com); write /after.txt x|,
            ~S|for h in example.com; do wget "https://$h"; done; write /after.txt x|
          ] do
        assert {:error, %Jido.Shell.Error{code: {:shell, :network_blocked}}} =
                 Bash.run(state, %{args: ["-c", script]}, fn _event -> :ok end),
               "expected #{script} to be blocked"

        refute VFS.exists?(workspace_id, "/after.txt"), "#{script} kept running"
      end
    end

    test "subshells use the command's network policy", %{state: state} do
      state = %{state | meta: %{execution_context: %{network: %{allow_domains: ["example.com"]}}}}

      {result, _events} =
        capture_events(fn emit ->
          Bash.run(state, %{args: ["-c", "(curl https://example.com)"]}, emit)
        end)

      assert {:error, %Jido.Shell.Error{code: {:command, :exit_code}}} = result
    end

    test "applies blocklists from execution context", %{state: state} do
      state = %{
        state
        | meta: %{
            execution_context: %{
              network: %{
                allow_domains: ["example.com"],
                block_domains: ["example.com"]
              }
            }
          }
      }

      {result, _events} =
        capture_events(fn emit ->
          Bash.run(state, %{args: ["-c", "curl https://example.com"]}, emit)
        end)

      assert {:error, %Jido.Shell.Error{code: {:shell, :network_blocked}, message: message}} =
               result

      assert message =~ "blocklisted"
    end
  end

  describe "integration with session" do
    test "applies script state updates to session", %{workspace_id: workspace_id} do
      {:ok, session_id} = ShellSession.start(workspace_id)
      {:ok, :subscribed} = ShellSessionServer.subscribe(session_id, self())

      {:ok, :accepted} =
        ShellSessionServer.run_command(session_id, "bash -c \"mkdir home; cd home\"")

      assert_receive {:jido_shell_session, ^session_id, {:command_started, _}}, 2_000
      assert_receive {:jido_shell_session, ^session_id, {:cwd_changed, "/home"}}, 2_000
      assert_receive {:jido_shell_session, ^session_id, :command_done}, 2_000

      {:ok, state} = ShellSessionServer.get_state(session_id)
      assert state.cwd == "/home"
    end

    test "supports per-command network execution context overrides", %{workspace_id: workspace_id} do
      {:ok, session_id} = ShellSession.start(workspace_id)
      {:ok, :subscribed} = ShellSessionServer.subscribe(session_id, self())

      {:ok, :accepted} =
        ShellSessionServer.run_command(session_id, "bash -c \"curl https://example.com\"")

      assert_receive {:jido_shell_session, ^session_id,
                      {:error, %Jido.Shell.Error{code: {:shell, :network_blocked}}}},
                     2_000

      {:ok, :accepted} =
        ShellSessionServer.run_command(
          session_id,
          "bash -c \"curl https://example.com\"",
          execution_context: %{network: %{allow_domains: ["example.com"]}}
        )

      assert_receive {:jido_shell_session, ^session_id,
                      {:error, %Jido.Shell.Error{code: {:command, :exit_code}}}},
                     2_000
    end

    test "stops the interpreter when the runtime limit kills the command", %{
      workspace_id: workspace_id
    } do
      {:ok, session_id} = ShellSession.start(workspace_id)
      {:ok, :subscribed} = ShellSessionServer.subscribe(session_id, self())

      {:ok, :accepted} =
        ShellSessionServer.run_command(session_id, "bash -c \"echo ready; sleep 5\"",
          execution_context: %{limits: %{max_runtime_ms: 500}}
        )

      # The interpreter printed this, so it is running.
      assert_receive {:jido_shell_session, ^session_id, {:output, "ready\n"}}, 2_000
      assert [interpreter] = interpreters(workspace_id)
      ref = Process.monitor(interpreter)

      assert_receive {:jido_shell_session, ^session_id,
                      {:error, %Jido.Shell.Error{code: {:command, :runtime_limit_exceeded}}}},
                     2_000

      assert_receive {:DOWN, ^ref, :process, ^interpreter, _}, 2_000
    end

    test "stops the interpreter if the command dies during prelude installation", %{state: state} do
      parent = self()

      # Hold the real interpreter before the script can run, even with a cached prelude.
      Mimic.stub(Elixir.Bash.Session, :execute, fn pid, _prelude, _opts ->
        send(parent, {:installing, pid})
        Process.sleep(:infinity)
      end)

      command =
        Task.async(fn -> Bash.run(state, %{args: ["-c", "echo ready"]}, &send(parent, &1)) end)

      assert_receive {:installing, interpreter}, 2_000
      assert [^interpreter] = interpreters(state.workspace_id)
      ref = Process.monitor(interpreter)
      assert Process.alive?(interpreter)

      assert nil == Task.shutdown(command, :brutal_kill)
      assert_receive {:DOWN, ^ref, :process, ^interpreter, _}, 2_000
      refute_received {:output, _}
    end
  end

  defp interpreters(workspace_id) do
    for {_id, pid} <- Elixir.Bash.Session.list(),
        match?(
          %{filesystem: {_, %{workspace_id: ^workspace_id}}},
          safe_state(pid)
        ),
        do: pid
  end

  defp safe_state(pid) do
    Elixir.Bash.Session.get_state(pid)
  catch
    :exit, _ -> nil
  end

  defp capture_events(fun) do
    emit = fn event ->
      send(self(), {:event, event})
      :ok
    end

    result = fun.(emit)
    {result, receive_all_events([])}
  end

  defp receive_all_events(acc) do
    receive do
      {:event, event} -> receive_all_events([event | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
