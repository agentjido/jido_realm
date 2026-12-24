defmodule Jido.Realm.Coverage.NativePreviewBranchesTest do
  use ExUnit.Case, async: false

  alias Jido.Realm.Preview.Native
  alias Jido.Realm.Runner

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    {:ok, _} = Application.ensure_all_started(:erlexec)
    {:ok, socket} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(socket)
    :ok = :gen_tcp.close(socket)

    config = %{
      owner: self(),
      name: "web",
      command: ["/bin/sh", "-c", "exec /bin/sleep 30"],
      cwd: dir,
      port: port
    }

    %{config: config}
  end

  defp request(opts \\ []) do
    {:ok, request} =
      Runner.preview_request(:native, "web", Keyword.put_new(opts, :timeout_ms, 5_000))

    request
  end

  defp dead_pid do
    pid = spawn(fn -> :ok end)
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _}, 5_000
    pid
  end

  defp wait_for_file(path) do
    unless File.exists?(path) do
      Process.sleep(10)
      wait_for_file(path)
    end
  end

  test "start refuses a request for a different port", %{config: config} do
    assert Native.start(config, Map.put(request(), :port, config.port + 1)) ==
             {:error, :native_service_unavailable}
  end

  test "start reports a launch failure when erlexec refuses the command", %{config: config} do
    config = %{config | command: []}

    assert Native.start(config, request()) == {:error, :runtime_launch_failed}
  end

  test "start reports an unknown outcome when the owner is already gone", %{config: config} do
    request = request()

    assert Native.start(%{config | owner: dead_pid()}, request) ==
             {:error, {:unknown, request.id}}
  end

  test "start stops the service and reports its exit when the owner leaves during readiness",
       %{config: config, tmp_dir: dir} do
    test = self()
    owner = spawn(fn -> receive do: (:stop -> :ok) end)
    request = request()
    command = ["/bin/sh", "-c", "printf started > started; exec /bin/sleep 30"]

    spawn(fn ->
      send(test, {:started, Native.start(%{config | owner: owner, command: command}, request)})
    end)

    wait_for_file(Path.join(dir, "started"))
    send(owner, :stop)

    assert_receive {:started, result}, 5_000

    assert result ==
             {:error,
              {:service_start_failed, %{id: request.id, reason: :service_exited, output: ""}}}
  end

  test "stop confirms cleanup when the guardian has already stopped" do
    handle = %{guardian: dead_pid(), process: dead_pid(), group: 2_147_483_000}

    assert Native.stop(%{}, handle) == :ok
  end

  test "stop cannot confirm cleanup of an unprobeable process group" do
    handle = %{guardian: dead_pid(), process: dead_pid(), group: 0}

    assert Native.stop(%{}, handle) == {:error, :cleanup_unconfirmed}
  end

  test "the guardian stops the service when its launcher exits abnormally",
       %{config: config, tmp_dir: dir} do
    test = self()
    erl = Path.join(List.to_string(:code.root_dir()), "bin/erl")

    server = ~S'''
    {ok, L} = gen_tcp:listen(list_to_integer(os:getenv("PORT")), [binary, {ip, {127,0,0,1}}, {active, false}, {reuseaddr, true}]),
    Loop = fun Serve() ->
        {ok, S} = gen_tcp:accept(L),
        _ = gen_tcp:recv(S, 0, 500),
        gen_tcp:send(S, <<"HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: 0\r\n\r\n">>),
        gen_tcp:close(S),
        Serve()
    end,
    Loop().
    '''

    config = %{config | command: [erl, "-noshell", "-noinput", "-eval", server], cwd: dir}
    request = request(timeout_ms: 20_000)

    launcher =
      spawn(fn ->
        send(test, {:started, Native.start(config, request)})
        receive do: (:crash -> exit(:launcher_failed))
      end)

    assert_receive {:started, {:ok, handle, %{host: "127.0.0.1", port: port}}}, 20_000
    assert port == config.port
    assert Native.running?(handle)

    guardian = Process.monitor(handle.guardian)
    send(launcher, :crash)

    assert_receive {:DOWN, ^guardian, :process, _, :normal}, 5_000
    refute Process.alive?(handle.process)
  end
end
