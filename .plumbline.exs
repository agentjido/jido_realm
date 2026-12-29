# The Jido standard makes Plumbline Credo a goal. The earlier Readable floor
# required it, so it stays required here.
#
# The integration and Docker suites and the Linux realm examples run in the
# same ExUnit run as coverage, and their Docker cases must pass, not skip.
# Browser, LM Studio and Apple Container cases stay excluded by their tags.
#
# The VFS adapter integration suites run offline (S3 uses an in-process fake
# when MinIO is absent). The live Sprite suite needs SPRITES_TOKEN and stays
# out. The Shell guardrails check namespace and layout conventions.

defmodule Jido.Shell.Plumbline.Guardrails do
  @moduledoc false
  @behaviour Plumbline.Plugin
  alias Plumbline.{Check, Command}

  @impl true
  def check, do: Check.new!(:required, "guardrails", equals: 0)

  @impl true
  def command, do: Command.mix(~w(jido_shell.guardrails))
end

[
  :jido,
  {:examples,
   skip: %{
     "examples/04_sandboxes_toolchains_and_services/04_07_run_on_apple_container" => [
       on: [:linux, :windows],
       reason: "Needs macOS on Apple silicon with the container CLI"
     ]
   }},
  :plumbline_credo,
  Jido.Shell.Plumbline.Guardrails,
  {:test_suite,
   docker: [tag: :docker, include: [:integration, :docker], min: 29],
   realm_examples: [
     files: [
       "examples/realm/01_organize_a_note/example_test.exs",
       "examples/realm/02_copy_between_realms/example_test.exs",
       "examples/realm/03_build_and_revise_a_report/example_test.exs",
       "examples/realm/11_work_on_a_shared_checkout/example_test.exs"
     ],
     min: 1
   ],
   vfs_integration: [
     files: [
       "test/jido_vfs/adapter/ets_integration_test.exs",
       "test/jido_vfs/adapter/git_integration_test.exs",
       "test/jido_vfs/adapter/in_memory_integration_test.exs",
       "test/jido_vfs/adapter/local_integration_test.exs",
       "test/jido_vfs/adapter/s3_integration_test.exs"
     ],
     include: [:integration],
     min: 90
   ]}
]
