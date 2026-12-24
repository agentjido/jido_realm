defmodule Jido.Realm.Coverage.HostErrorTest do
  use ExUnit.Case, async: true

  alias Jido.Realm.Host.Error

  test ":enotempty maps to :directory_not_empty" do
    assert %Error{
             code: :directory_not_empty,
             operation: :delete,
             resource: "ws",
             message: "The directory is not empty.",
             details: %{cause: ":enotempty"}
           } = Error.from_reason(:delete, "ws", :enotempty)
  end

  test ":input_busy maps to :input_busy" do
    assert %Error{code: :input_busy, message: "The input pipe is busy."} =
             Error.from_reason(:input, "ws", :input_busy)
  end

  test ":batch_timeout maps to :batch_timeout" do
    assert %Error{code: :batch_timeout, message: "The batch deadline expired."} =
             Error.from_reason(:batch, "ws", :batch_timeout)
  end

  test ":opener_unavailable maps to :opener_unavailable" do
    assert %Error{
             code: :opener_unavailable,
             operation: :open,
             resource: nil,
             message: "The workspace caller is unavailable."
           } = Error.from_reason(:open, nil, :opener_unavailable)
  end

  test ":snapshot_store_unconfigured maps to :snapshot_store_unconfigured" do
    assert %Error{
             code: :snapshot_store_unconfigured,
             message: "The profile has no configured snapshot store."
           } = Error.from_reason(:save, "ws", :snapshot_store_unconfigured)
  end

  test ":snapshot_too_large maps to :snapshot_too_large" do
    assert %Error{code: :snapshot_too_large, message: "The saved tree exceeds the store limits."} =
             Error.from_reason(:save, "ws", :snapshot_too_large)
  end

  test "a missing Apple Container CLI maps to :backend_unavailable with its own message" do
    assert %Error{
             code: :backend_unavailable,
             message: "Workspace could not find the Apple Container CLI on PATH.",
             details: %{cause: "{:backend_unavailable, :apple_container, :cli_not_found}"}
           } =
             Error.from_reason(
               :open,
               nil,
               {:backend_unavailable, :apple_container, :cli_not_found}
             )
  end

  test "an unreachable Apple Container service maps to :backend_unavailable with its own message" do
    assert %Error{
             code: :backend_unavailable,
             message: "Workspace could not reach the Apple Container service."
           } =
             Error.from_reason(
               :open,
               nil,
               {:backend_unavailable, :apple_container, :service_unavailable}
             )
  end

  test "an unsupported Apple Container version maps to :backend_unavailable with its own message" do
    assert %Error{
             code: :backend_unavailable,
             message: "Workspace requires Apple Container 1.x, version 1.7.1 or later."
           } =
             Error.from_reason(
               :open,
               nil,
               {:backend_unavailable, :apple_container, :unsupported_version}
             )
  end
end
