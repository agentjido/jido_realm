defmodule Jido.Realm.Coverage.FacadeBranchesTest do
  use ExUnit.Case, async: true

  alias Jido.Realm
  alias Jido.Realm.{Memory, Placement, Plugin, Profile, Runner, Session}

  defmodule Guest do
    @moduledoc false
    @behaviour Jido.Realm.Runner

    @impl true
    def prepare(_runtime, _lease, options), do: {:ok, options}

    @impl true
    def execute(_options, request, _grants),
      do: {:ok, Runner.result(:succeeded, 0, "ran " <> request.entrypoint)}
  end

  defmodule NoRevision do
    @moduledoc false
    def run(_handle, :read_revision, _path, _input), do: {:ok, %{content: "x", revision: nil}}
    def run(_handle, _operation, _path, _input), do: {:error, :unexpected}
  end

  test "move without a source revision writes nothing" do
    target = start_supervised!(Memory)

    context =
      context(%{
        bindings: %{
          "a" => %{target: {NoRevision, nil}, grants: :all},
          "b" => %{target: {Memory, target}, grants: :all}
        }
      })

    assert {:error, :source_revision_unavailable} =
             Realm.move(context, {:a, "in.txt"}, {:b, "out.txt"})

    assert {:error, _} = Memory.run(target, :read, "out.txt", nil)
  end

  test "save on a managed session without snapshots returns :snapshot_unavailable" do
    context = session_context()
    assert {:error, :snapshot_unavailable} = Realm.save(context, nil)
  end

  test "exec with a malformed request returns :invalid_request" do
    context = session_context()

    for request <- [{:unknown, :bash, "x"}, {:entrypoint, :lua}, {:script, :lua, "x"}] do
      assert {:error, :invalid_request} = Realm.exec(context, nil, request, [])
    end

    assert {:error, :invalid_request} = Realm.exec(context, nil, :lua)
    assert {:error, :invalid_run_options} = Realm.exec(context, nil, {:shell, :bash, "x"}, %{})
  end

  test "exec accepts every request kind in the request type" do
    {:ok, types} = Code.Typespec.fetch_types(Realm)

    kinds =
      for {:type, {:request, {:type, _, :union, tuples}, []}} <- types,
          {:type, _, :tuple, [{:atom, _, kind} | _]} <- tuples,
          do: kind

    assert Enum.sort(kinds) == [:command, :entrypoint, :shell]
    context = context(%{binding: %{target: {Memory, start_supervised!(Memory)}, grants: :all}})

    for kind <- kinds do
      assert {:error, :managed_session_required} =
               Realm.exec(context, nil, {kind, :name, "x"}, [])
    end
  end

  test "expose_port rejects options that are not a keyword list" do
    context = session_context()

    assert {:error, :invalid_port_options} =
             Realm.expose_port(context, nil, "service", :http, %{access: :private})

    assert {:error, :invalid_port_options} =
             Realm.expose_port(context, nil, "service", :http, bogus: true)
  end

  test "copy_stream rejects unknown or malformed options before streaming" do
    {context, _source, target} = stream_context()

    for opts <- [%{replace: true}, [bogus: true], [chunk_size: 0], [:replace]] do
      assert {:error, :invalid_file_options} =
               Realm.copy_stream(context, {:a, "in.txt"}, {:b, "out.txt"}, opts)
    end

    assert {:error, _} = Memory.run(target, :read, "out.txt", nil)
  end

  test "exec with a runtime and entry point uses default options" do
    context = session_context()
    assert {:error, :unsupported_runtime} = Realm.exec(context, nil, :lua, "main.lua")
  end

  # apply/3 calls the deprecated API without a compile-time deprecation warning.
  test "start_preview on Bash with only a source reference starts a checked preview" do
    context = session_context()

    assert {:error, :preview_unavailable} =
             apply(Realm, :start_preview, [context, nil, :bash, :site, [source_ref: "abc"]])
  end

  test "start_checked_preview on a file backend requires a managed session" do
    context = context(%{binding: %{target: {Memory, start_supervised!(Memory)}, grants: :all}})

    assert {:error, :managed_session_required} =
             apply(Realm, :start_checked_preview, [context, nil, :site, "abc"])
  end

  test "invoke returns the whole result when a command runs on a runner" do
    commands = %{
      build: %{schema: Jido.Joi.object(%{}), grant: :build, exec: {:entrypoint, :bash, "b.sh"}}
    }

    context = session_context(runners: %{bash: {Guest, []}}, commands: commands)

    assert {:ok, %{status: :succeeded, output: "ran b.sh", runtime: :bash, id: id}} =
             Realm.invoke(context, nil, :build, %{})

    assert is_binary(id)
  end

  test "invoke wraps a host callback's value so it differs from a Realm error" do
    commands = %{
      denied: callback(fn -> {:error, :permission_denied} end),
      done: callback(fn -> :done end)
    }

    context = session_context(commands: commands)

    assert {:ok, {:value, {:error, :permission_denied}}} =
             Realm.invoke(context, nil, :denied, %{})

    assert {:ok, {:value, :done}} = Realm.invoke(context, nil, :done, %{})

    %{plugin_inputs: %{Plugin => %{runtime: %{binding: binding}}}} = context
    limited = context(%{binding: %{binding | grants: [:read]}})
    assert {:error, :permission_denied} = Realm.invoke(limited, nil, :done, %{})
  end

  test "copy_stream with default options copies a file between Realms" do
    {context, source, target} = stream_context()

    assert {:ok, %{operation: :write_stream, path: "out.txt"}} =
             Realm.copy_stream(context, {:a, "in.txt"}, {:b, "out.txt"})

    assert {:ok, "streamed"} = Memory.run(target, :read, "out.txt", nil)
    assert {:ok, "streamed"} = Memory.run(source, :read, "in.txt", nil)
  end

  defp session_context(opts \\ []) do
    {:ok, profile} = Profile.resolve(:program)

    session =
      start_supervised!(
        {Session, [owner: self(), profile: profile, provider: {Placement, :memory}] ++ opts}
      )

    assert {:ok, _} = Session.open(session, profile)
    context(%{binding: %{target: {:session, session, profile}, grants: :all}})
  end

  defp stream_context do
    source = start_supervised!(Memory, id: :source)
    target = start_supervised!(Memory, id: :target)
    assert :ok = Memory.run(source, :create, "in.txt", "streamed")

    context =
      context(%{
        bindings: %{
          "a" => %{target: {Memory, source}, grants: :all},
          "b" => %{target: {Memory, target}, grants: :all}
        }
      })

    {context, source, target}
  end

  defp callback(result),
    do: %{schema: Jido.Joi.object(%{}), grant: :call, read: [], run: fn _, _ -> result.() end}

  defp context(runtime), do: %{plugin_inputs: %{Plugin => %{runtime: runtime}}}
end
