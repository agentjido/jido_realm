defmodule Jido.VFS.CopyBetween do
  @moduledoc false
  # Cross-filesystem copy strategies for Jido.VFS.copy_between_filesystem/3.

  import Jido.VFS,
    only: [supports?: 2, unsupported: 2, normalize_adapter_call: 1, chunk: 2, jido_vfs_error?: 1]

  alias Jido.VFS.Errors

  @doc false
  @spec copy_between_with_strategy(
          {Jido.VFS.filesystem(), Path.t()},
          {Jido.VFS.filesystem(), Path.t()},
          :native | :stream | :tempfile,
          keyword()
        ) :: :ok | {:error, term()}
  def copy_between_with_strategy(
        {{adapter, config_source}, source_path},
        {{adapter, config_destination}, destination_path},
        :native,
        opts
      ) do
    if supports?({adapter, config_source}, :copy_between) do
      normalize_adapter_call(fn ->
        adapter.copy(
          config_source,
          source_path,
          config_destination,
          destination_path,
          copy_between_runtime_opts(opts)
        )
      end)
    else
      unsupported(adapter, :copy_between)
    end
  end

  def copy_between_with_strategy({{adapter, _config}, _path}, _destination, :native, _opts) do
    unsupported(adapter, :copy_between)
  end

  def copy_between_with_strategy(source, destination, :stream, opts) do
    copy_via_stream(source, destination, opts)
  end

  def copy_between_with_strategy(source, destination, :tempfile, opts) do
    copy_via_tempfile(source, destination, opts)
  end

  @doc false
  @spec copy_between_runtime_opts(keyword()) :: keyword()
  def copy_between_runtime_opts(opts) do
    Keyword.drop(opts, [:copy_between_strategy, :copy_between_temp_dir, :chunk_size])
  end

  defp copy_between_stream_opts(opts, chunk_size) do
    opts
    |> copy_between_runtime_opts()
    |> Keyword.put(:chunk_size, chunk_size)
  end

  @doc false
  @spec copy_between_strategy_from_opts(keyword()) ::
          {:ok, :native | :stream | :tempfile} | {:error, term()}
  def copy_between_strategy_from_opts(opts) do
    case Keyword.get(opts, :copy_between_strategy, :tempfile) do
      strategy when strategy in [:native, :stream, :tempfile] ->
        {:ok, strategy}

      strategy ->
        {:error,
         Errors.AdapterError.exception(
           adapter: Jido.VFS,
           reason: %{
             operation: :copy_between_filesystem,
             reason: {:invalid_copy_between_strategy, strategy},
             allowed_strategies: [:native, :stream, :tempfile]
           }
         )}
    end
  end

  defp copy_via_stream(
         {source_filesystem, source_path},
         {destination_filesystem, destination_path},
         opts
       ) do
    adapter_opts = copy_between_runtime_opts(opts)

    with {:ok, chunk_size} <- copy_between_chunk_size_from_opts(opts),
         stream_opts = copy_between_stream_opts(opts, chunk_size),
         {:ok, chunks} <-
           source_copy_chunks(source_filesystem, source_path, stream_opts, chunk_size),
         :ok <-
           write_copy_chunks_to_destination(
             {source_path, destination_filesystem, destination_path},
             chunks,
             stream_opts,
             adapter_opts
           ) do
      :ok
    end
  end

  defp source_copy_chunks(source_filesystem, source_path, opts, chunk_size) do
    if supports?(source_filesystem, :read_stream) do
      case Jido.VFS.read_stream(source_filesystem, source_path, opts) do
        {:ok, read_stream} -> {:ok, read_stream}
        {:error, reason} -> copy_side_error(:source, source_path, reason)
      end
    else
      case Jido.VFS.read(source_filesystem, source_path, copy_between_runtime_opts(opts)) do
        {:ok, contents} -> {:ok, chunk(contents, chunk_size)}
        {:error, reason} -> copy_side_error(:source, source_path, reason)
      end
    end
  end

  defp write_copy_chunks_to_destination(
         {source_path, destination_filesystem, destination_path},
         chunks,
         stream_opts,
         adapter_opts
       ) do
    chunks = label_source_failures(chunks)
    target = destination_write_target(destination_filesystem, destination_path)

    result =
      try do
        with :ok <-
               write_chunks(
                 destination_filesystem,
                 {target, destination_path},
                 chunks,
                 stream_opts,
                 adapter_opts
               ) do
          publish_write_target(destination_filesystem, target, destination_path, adapter_opts)
        end
      rescue
        error -> copy_side_error(:destination, destination_path, error)
      catch
        :throw, {:copy_source_failure, kind, reason, stacktrace} ->
          copy_side_error(:source, source_path, failure_reason(kind, reason, stacktrace))

        :throw, {:copy_destination_failure, kind, reason, stacktrace} ->
          copy_side_error(
            :destination,
            destination_path,
            failure_reason(kind, reason, stacktrace)
          )

        kind, reason ->
          copy_side_error(:destination, destination_path, %{kind: kind, reason: reason})
      end

    if result != :ok, do: discard_write_target(destination_filesystem, target, adapter_opts)
    result
  end

  # A stream copy never writes to the destination until the source is fully read,
  # so a failed copy leaves an existing destination unchanged. Incremental writes go
  # to a staging file beside the destination that a move publishes; a destination
  # that cannot move receives the buffered contents in one write.
  defp destination_write_target(destination_filesystem, destination_path) do
    if supports?(destination_filesystem, :move) and
         (supports?(destination_filesystem, :write_stream) or
            supports?(destination_filesystem, :append)) do
      staging_name =
        ".#{Path.basename(destination_path)}.jido_vfs_copy_" <>
          Integer.to_string(System.unique_integer([:positive, :monotonic]))

      {:staged, Path.join(Path.dirname(destination_path), staging_name)}
    else
      :buffered
    end
  end

  defp publish_write_target(_destination_filesystem, :buffered, _destination_path, _opts),
    do: :ok

  defp publish_write_target(
         destination_filesystem,
         {:staged, staging_path},
         destination_path,
         opts
       ) do
    case Jido.VFS.move(destination_filesystem, staging_path, destination_path, opts) do
      :ok -> :ok
      {:error, reason} -> copy_side_error(:destination, destination_path, reason)
    end
  end

  defp discard_write_target(_destination_filesystem, :buffered, _opts), do: :ok

  defp discard_write_target(destination_filesystem, {:staged, staging_path}, opts) do
    Jido.VFS.delete(destination_filesystem, staging_path, opts)
    :ok
  rescue
    _ -> :ok
  end

  # The destination consumes the lazy source, so a source failure would surface
  # inside the destination write. Tag each side's failures to report the right one.
  defp label_source_failures(chunks) do
    fn acc, fun ->
      try do
        Enumerable.reduce(chunks, acc, fn chunk, acc ->
          try do
            fun.(chunk, acc)
          catch
            kind, reason ->
              throw({:copy_destination_failure, kind, reason, __STACKTRACE__})
          end
        end)
      catch
        :throw, {:copy_destination_failure, _, _, _} = failure -> throw(failure)
        kind, reason -> throw({:copy_source_failure, kind, reason, __STACKTRACE__})
      end
    end
  end

  defp failure_reason(:error, reason, stacktrace),
    do: Exception.normalize(:error, reason, stacktrace)

  defp failure_reason(kind, reason, _stacktrace), do: %{kind: kind, reason: reason}

  # Errors name the destination path even when the bytes go to a staging path.
  defp write_chunks(
         destination_filesystem,
         {target, destination_path},
         chunks,
         stream_opts,
         adapter_opts
       ) do
    case target do
      {:staged, staging_path} ->
        if supports?(destination_filesystem, :write_stream) do
          with {:ok, write_stream} <-
                 open_destination_write_stream(
                   destination_filesystem,
                   staging_path,
                   stream_opts,
                   adapter_opts
                 ) do
            Enum.into(chunks, write_stream)
            :ok
          else
            {:error, reason} -> copy_side_error(:destination, destination_path, reason)
          end
        else
          with :ok <- Jido.VFS.write(destination_filesystem, staging_path, "", adapter_opts) do
            Enum.reduce_while(chunks, :ok, fn chunk, :ok ->
              case Jido.VFS.append(destination_filesystem, staging_path, chunk, adapter_opts) do
                :ok ->
                  {:cont, :ok}

                {:error, reason} ->
                  {:halt, copy_side_error(:destination, destination_path, reason)}
              end
            end)
          else
            {:error, reason} -> copy_side_error(:destination, destination_path, reason)
          end
        end

      :buffered ->
        contents =
          chunks
          |> Enum.reduce([], fn chunk, acc -> [acc, chunk] end)
          |> IO.iodata_to_binary()

        case Jido.VFS.write(destination_filesystem, destination_path, contents, adapter_opts) do
          :ok -> :ok
          {:error, reason} -> copy_side_error(:destination, destination_path, reason)
        end
    end
  end

  defp copy_via_tempfile(
         {source_filesystem, source_path},
         {destination_filesystem, destination_path},
         opts
       ) do
    temp_dir = Keyword.get(opts, :copy_between_temp_dir, System.tmp_dir!())
    adapter_opts = copy_between_runtime_opts(opts)

    with {:ok, chunk_size} <- copy_between_chunk_size_from_opts(opts),
         :ok <- ensure_copy_temp_dir(temp_dir) do
      stream_opts = copy_between_stream_opts(opts, chunk_size)

      temp_path =
        Path.join(
          temp_dir,
          "jido_vfs_copy_#{System.unique_integer([:positive, :monotonic])}"
        )

      try do
        with :ok <-
               copy_source_into_tempfile(
                 source_filesystem,
                 source_path,
                 temp_path,
                 stream_opts,
                 chunk_size
               ),
             :ok <-
               copy_tempfile_into_destination(
                 destination_filesystem,
                 destination_path,
                 temp_path,
                 adapter_opts,
                 stream_opts,
                 chunk_size
               ) do
          :ok
        end
      rescue
        e -> {:error, Errors.to_error(e)}
      catch
        kind, reason ->
          {:error,
           Errors.AdapterError.exception(
             adapter: Jido.VFS,
             reason: %{operation: :copy_between_filesystem, kind: kind, reason: reason}
           )}
      after
        File.rm(temp_path)
      end
    end
  end

  defp ensure_copy_temp_dir(temp_dir) do
    case File.mkdir_p(temp_dir) do
      :ok ->
        :ok

      {:error, reason} ->
        {:error,
         Errors.AdapterError.exception(
           adapter: Jido.VFS,
           reason: %{
             operation: :copy_between_filesystem,
             reason: {:temp_dir_unavailable, temp_dir, reason}
           }
         )}
    end
  end

  @doc false
  @spec copy_between_chunk_size_from_opts(keyword()) :: {:ok, pos_integer()} | {:error, term()}
  def copy_between_chunk_size_from_opts(opts) do
    case Keyword.get(opts, :chunk_size, 64 * 1024) do
      size when is_integer(size) and size > 0 ->
        {:ok, size}

      size ->
        {:error,
         Errors.AdapterError.exception(
           adapter: Jido.VFS,
           reason: %{
             operation: :copy_between_filesystem,
             reason: {:invalid_chunk_size, size}
           }
         )}
    end
  end

  @doc false
  @spec normalize_copy_paths(Path.t(), Path.t()) ::
          {:ok, Path.t(), Path.t()} | {:error, {:source | :destination, term()}}
  def normalize_copy_paths(source_path, destination_path) do
    case Jido.VFS.RelativePath.normalize(source_path) do
      {:ok, normalized_source} ->
        case Jido.VFS.RelativePath.normalize(destination_path) do
          {:ok, normalized_destination} ->
            {:ok, normalized_source, normalized_destination}

          {:error, reason} ->
            {:error, {:destination, reason}}
        end

      {:error, reason} ->
        {:error, {:source, reason}}
    end
  end

  defp copy_source_into_tempfile(source_filesystem, source_path, temp_path, opts, chunk_size) do
    if supports?(source_filesystem, :read_stream) do
      with {:ok, read_stream} <-
             Jido.VFS.read_stream(
               source_filesystem,
               source_path,
               Keyword.put(opts, :chunk_size, chunk_size)
             ),
           {:ok, file} <- File.open(temp_path, [:write, :binary]) do
        try do
          Enum.each(read_stream, &IO.binwrite(file, &1))
          :ok
        rescue
          error ->
            copy_side_error(:source, source_path, error)
        catch
          kind, reason ->
            copy_side_error(:source, source_path, %{kind: kind, reason: reason})
        after
          File.close(file)
        end
      else
        {:error, reason} ->
          copy_side_error(:source, source_path, reason)
      end
    else
      with {:ok, contents} <-
             Jido.VFS.read(source_filesystem, source_path, copy_between_runtime_opts(opts)),
           :ok <- File.write(temp_path, contents) do
        :ok
      else
        {:error, reason} ->
          copy_side_error(:source, source_path, reason)
      end
    end
  end

  defp copy_tempfile_into_destination(
         destination_filesystem,
         destination_path,
         temp_path,
         opts,
         stream_opts,
         chunk_size
       ) do
    if supports?(destination_filesystem, :write_stream) do
      with {:ok, write_stream} <-
             open_destination_write_stream(
               destination_filesystem,
               destination_path,
               stream_opts,
               opts
             ) do
        try do
          temp_path
          |> File.stream!(chunk_size, [])
          |> Enum.into(write_stream)

          :ok
        rescue
          error ->
            copy_side_error(:destination, destination_path, error)
        catch
          kind, reason ->
            copy_side_error(:destination, destination_path, %{kind: kind, reason: reason})
        end
      else
        {:error, reason} ->
          copy_side_error(:destination, destination_path, reason)
      end
    else
      if supports?(destination_filesystem, :append) do
        with :ok <- Jido.VFS.write(destination_filesystem, destination_path, "", opts),
             {:ok, file} <- File.open(temp_path, [:read, :binary]) do
          try do
            IO.binstream(file, chunk_size)
            |> Enum.reduce_while(:ok, fn chunk, :ok ->
              case Jido.VFS.append(destination_filesystem, destination_path, chunk, opts) do
                :ok ->
                  {:cont, :ok}

                {:error, reason} ->
                  {:halt, copy_side_error(:destination, destination_path, reason)}
              end
            end)
          rescue
            error ->
              copy_side_error(:destination, destination_path, error)
          catch
            kind, reason ->
              copy_side_error(:destination, destination_path, %{kind: kind, reason: reason})
          after
            File.close(file)
          end
        else
          {:error, reason} ->
            copy_side_error(:destination, destination_path, reason)
        end
      else
        with {:ok, contents} <- File.read(temp_path),
             :ok <- Jido.VFS.write(destination_filesystem, destination_path, contents, opts) do
          :ok
        else
          {:error, reason} ->
            copy_side_error(:destination, destination_path, reason)
        end
      end
    end
  end

  defp copy_side_error(side, path, reason) do
    reason =
      case reason do
        {:error, nested_reason} -> nested_reason
        other -> other
      end

    if jido_vfs_error?(reason) do
      {:error, reason}
    else
      {:error,
       Errors.AdapterError.exception(
         adapter: Jido.VFS,
         reason: %{operation: :copy_between_filesystem, side: side, path: path, reason: reason}
       )}
    end
  end

  defp open_destination_write_stream(
         destination_filesystem,
         destination_path,
         stream_opts,
         adapter_opts
       ) do
    with :ok <-
           ensure_destination_write_target(destination_filesystem, destination_path, adapter_opts),
         {:ok, write_stream} <-
           Jido.VFS.write_stream(destination_filesystem, destination_path, stream_opts) do
      {:ok, write_stream}
    end
  end

  defp ensure_destination_write_target(destination_filesystem, destination_path, opts) do
    case Jido.VFS.write(destination_filesystem, destination_path, "", opts) do
      :ok -> :ok
      {:error, %Errors.UnsupportedOperation{operation: :write}} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end
end
