defmodule Jido.Realm.NamedRealmsTest do
  use ExUnit.Case, async: true

  import Jido.Realm.Conformance.Scenarios, only: [realm_case: 3]

  alias Jido.Realm.Conformance.{Files, LocalFixture, MemoryFixture}

  defmodule TwoRealmAgent do
    use Jido.Agent, name: "realm_two_file_agent", plugins: [Jido.Realm.Plugin]

    realms do
      realm(:source, profile: :files)
      realm(:target, profile: :files)
    end
  end

  test "Realm actions publish JSON contracts that name Realms with strings" do
    for action <- [Jido.Realm.FileAction, Jido.Realm.RunAction, Jido.Realm.WorkspaceAction] do
      assert %{"input_schema" => %{"properties" => %{"realm" => realm}}} =
               action.authoring_contract()

      assert %{"type" => "string"} in realm["anyOf"]
    end

    assert {:ok, %{realm: "work", runtime: "bash"}} =
             Jido.Realm.RunAction.validate_params(%{
               realm: :work,
               runtime: :bash,
               entrypoint: "main.sh"
             })
  end

  realm_case "file Signals select a declared Realm",
    agent: TwoRealmAgent,
    cases: [local_and_memory: [source: LocalFixture, target: MemoryFixture]] do
    %{agent: agent, observe: %{source: source, target: target}} ->
      Files.assert_reply(agent, :create, "note.txt", %{realm: "source", content: "local"})
      Files.assert_reply(agent, :create, "note.txt", %{realm: :target, content: "memory"})

      Files.assert_rejected(agent, :create, "blocked.txt", :unknown_realm, %{
        realm: "unlisted",
        content: "denied"
      })

      assert source.("note.txt") == {:ok, "local"}
      assert target.("note.txt") == {:ok, "memory"}
      assert source.("blocked.txt") == {:error, :not_found}
      assert target.("blocked.txt") == {:error, :not_found}
  end
end
