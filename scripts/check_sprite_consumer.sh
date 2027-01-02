#!/usr/bin/env bash
set -euo pipefail

# Exercise the same SDK calls as the Realm tests, but resolve the dependency
# tree from an application that gets Realm through a parent library.
REALM_ROOT=$(cd "$(dirname "$0")/.." && pwd)
export REALM_ROOT
consumer=$(mktemp -d)
trap 'rm -rf "$consumer"' EXIT
cd "$consumer"
cp "$REALM_ROOT/mix.lock" .
mkdir parent
cat >parent/mix.exs <<'ELIXIR'
defmodule Parent.MixProject do
  use Mix.Project

  def project do
    [app: :parent, version: "0.1.0", deps: [{:jido_realm, path: System.fetch_env!("REALM_ROOT")}]]
  end
end
ELIXIR
cat >mix.exs <<'ELIXIR'
defmodule Consumer.MixProject do
  use Mix.Project

  def project do
    deps = [
      {:parent, path: "parent"},
      {:sprites, "~> 0.3.0"},
      # The consumer in #102 needs this while Sprites caps Cowlib at 2.19.x.
      {:cowlib, "~> 2.24.0", override: true}
    ]

    [app: :consumer, version: "0.1.0", deps: deps]
  end
end
ELIXIR

mix deps.get --check-locked
mix compile --warnings-as-errors
mix run -e '
  root = System.fetch_env!("REALM_ROOT")
  ExUnit.start(exclude: [:live_sprite])
  for name <- ~w(scenarios agent_jobs files) do
    Code.require_file("test/support/conformance/#{name}.ex", root)
  end
  Code.require_file("test/integration/06_provider_lifecycle/06_04_allocate_or_reuse_a_sprite/sprite_lifecycle_test.exs", root)
'
