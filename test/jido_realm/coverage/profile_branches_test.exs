defmodule Jido.Realm.Coverage.ProfileBranchesTest do
  use ExUnit.Case, async: true

  alias Jido.Realm.Host.Profile
  alias Jido.Realm.TestSupport.AppConfig

  test "schema parses a profile and applies its defaults" do
    assert Zoi.parse(Profile.schema(), %{provider: :memory, policy: :read_only}) ==
             {:ok,
              %{provider: :memory, policy: :read_only, discovery: %{}, limits: %{}, require: %{}}}
  end

  test "fetch rejects a profile reference that is neither a name nor a map" do
    assert Profile.fetch("build") == {:error, :invalid_profile}
    assert Profile.fetch(nil) == {:error, :invalid_profile}
  end

  test "fetch rejects profile options that are a list but not a keyword list" do
    name = AppConfig.unique(:build)
    AppConfig.put(:profiles, %{name => [:memory, :read_only]})

    assert Profile.fetch(name) == {:error, :invalid_profile}
  end

  test "fetch rejects a runner on a provider other than local" do
    assert Profile.fetch(%{
             provider: :docker,
             image: "bash:5.2",
             runner: :erlexec,
             policy: :read_only
           }) ==
             {:error, :invalid_profile}

    assert {:ok, %{runner: :erlexec}} =
             Profile.fetch(%{provider: :local, runner: :erlexec, policy: :read_only})
  end

  test "fetch rejects a checkout on an Apple Container profile" do
    assert Profile.fetch(%{
             provider: :apple_container,
             image: "alpine:latest",
             checkout: "/srv/checkout",
             policy: :read_only
           }) == {:error, :invalid_profile}
  end

  test "fetch rejects infrastructure on a built-in provider" do
    assert Profile.fetch(%{provider: :memory, infrastructure: "machines", policy: :read_only}) ==
             {:error, :invalid_profile}
  end
end

defmodule Jido.Realm.Coverage.ProfileConfigShapeTest do
  # Replaces the whole :jido_realm profiles application env, so these run
  # after the async tests.
  use ExUnit.Case, async: false

  alias Jido.Realm.Host.Profile

  setup do
    previous = Application.fetch_env(:jido_realm, :profiles)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:jido_realm, :profiles, value)
        :error -> Application.delete_env(:jido_realm, :profiles)
      end
    end)
  end

  test "fetch reads a keyword profile from keyword profiles config" do
    Application.put_env(:jido_realm, :profiles, build: [provider: :memory, policy: :read_only])

    assert Profile.fetch(:build) ==
             {:ok,
              %{provider: :memory, policy: :read_only, discovery: %{}, limits: %{}, require: %{}}}

    assert Profile.fetch(:other) == {:error, :unknown_profile}
  end

  test "fetch reports an unknown profile when the profiles config is not a collection" do
    Application.put_env(:jido_realm, :profiles, :none)

    assert Profile.fetch(:build) == {:error, :unknown_profile}
  end
end
