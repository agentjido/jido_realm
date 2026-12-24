defmodule Jido.Realm.Coverage.DoctorBranchesTest do
  # Changes PATH and Chrome variables and binds the LM Studio port.
  use ExUnit.Case, async: false

  alias Jido.Realm.Doctor

  @moduletag :tmp_dir

  defp set_env(key, value) do
    previous = System.get_env(key)
    if value, do: System.put_env(key, value), else: System.delete_env(key)

    on_exit(fn ->
      if previous, do: System.put_env(key, previous), else: System.delete_env(key)
    end)
  end

  test "browser lane falls back to the macOS Chrome path when no Chromium is on PATH",
       %{tmp_dir: dir} do
    set_env("PATH", dir)
    set_env("JIDO_REALM_CHROME", nil)

    assert %{lanes: [%{name: :browser, status: :attention, checks: checks}]} =
             Doctor.report([:browser])

    assert List.last(checks) == %{
             id: :chrome,
             status: :missing,
             detail: "Install Chromium or set JIDO_REALM_CHROME to an executable"
           }
  end

  test "lmstudio lane is ready when localhost port 1234 accepts connections" do
    case :gen_tcp.listen(1234, [:binary, ip: {127, 0, 0, 1}, active: false, reuseaddr: true]) do
      {:ok, listener} ->
        on_exit(fn -> :gen_tcp.close(listener) end)

        assert Doctor.report([:lmstudio]).lanes == [
                 %{
                   name: :lmstudio,
                   status: :ready,
                   checks: [
                     %{
                       id: :lmstudio_listener,
                       status: :ok,
                       detail: "Port 1234 accepts connections. Model and auth are unverified"
                     }
                   ]
                 }
               ]

      {:error, :eaddrinuse} ->
        flunk("port 1234 is already in use; stop the listener to run this check")
    end
  end
end
