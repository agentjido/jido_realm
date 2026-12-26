defmodule Jido.VFS.Adapter.Sprite.Versioning do
  @moduledoc """
  Versioning wrapper for Sprite adapter.

  Sprite checkpoints are VM-wide snapshots. This wrapper maps checkpoint
  operations into the polymorphic `Jido.VFS.Adapter.Versioning` interface.
  """

  @behaviour Jido.VFS.Adapter.Versioning

  alias Jido.VFS.Adapter.Sprite
  alias Jido.VFS.Errors.AdapterError
  alias Jido.VFS.Revision

  @impl Jido.VFS.Adapter.Versioning
  def commit(config, message \\ nil, _opts \\ []) do
    comment = message || "checkpoint #{DateTime.utc_now() |> DateTime.to_iso8601()}"

    case Sprite.create_checkpoint(config, comment: comment) do
      {:ok, _version_id} -> :ok
      error -> error
    end
  end

  @impl Jido.VFS.Adapter.Versioning
  def revisions(config, _path \\ ".", opts \\ []) do
    with {:ok, versions} <- Sprite.versions_for_revisions(config),
         {:ok, revisions} <- to_revisions(versions, []) do
      filtered =
        revisions
        |> filter_since(opts[:since])
        |> filter_until(opts[:until])
        |> apply_limit(opts[:limit])

      {:ok, filtered}
    end
  end

  @impl Jido.VFS.Adapter.Versioning
  def read_revision(config, path, revision, _opts \\ []) do
    Sprite.read_version(config, path, revision)
  end

  @impl Jido.VFS.Adapter.Versioning
  def rollback(config, revision, opts \\ []) do
    path = Keyword.get(opts, :path)

    if is_binary(path) and path != "" do
      with {:ok, content} <- Sprite.read_version(config, path, revision),
           :ok <- Sprite.write(config, path, content, []) do
        :ok
      end
    else
      Sprite.restore_version(config, ".", revision)
    end
  end

  defp filter_since(revisions, nil), do: revisions

  defp filter_since(revisions, since),
    do: Enum.reject(revisions, &(DateTime.compare(&1.timestamp, since) == :lt))

  defp filter_until(revisions, nil), do: revisions

  defp filter_until(revisions, until),
    do: Enum.reject(revisions, &(DateTime.compare(&1.timestamp, until) == :gt))

  defp apply_limit(revisions, nil), do: revisions
  defp apply_limit(revisions, limit), do: Enum.take(revisions, limit)

  defp to_revisions([], acc), do: {:ok, Enum.reverse(acc)}

  defp to_revisions([%{version_id: version_id, timestamp: timestamp} = entry | rest], acc) do
    with true <- is_integer(timestamp),
         {:ok, datetime} <- DateTime.from_unix(timestamp) do
      revision = %Revision{
        sha: version_id,
        author_name: "Sprite Checkpoint",
        author_email: "sprites@jido.vfs.local",
        message: "Sprite checkpoint #{version_id}",
        timestamp: datetime
      }

      to_revisions(rest, [revision | acc])
    else
      _ ->
        {:error,
         AdapterError.exception(
           adapter: Sprite,
           reason: %{operation: :revisions, reason: {:malformed_revision, entry}}
         )}
    end
  end
end
