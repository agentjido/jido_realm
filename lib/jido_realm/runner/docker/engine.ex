defmodule Jido.Realm.Runner.Docker.Engine do
  @moduledoc false

  alias Jido.Realm.Runner.CLI

  @timeout 3_000

  @typedoc "Docker CLI transport: the executable, global flags, and the preview network."
  @type config :: %{
          required(:docker) => String.t(),
          required(:prefix) => [String.t()],
          optional(:network) => String.t() | nil,
          optional(atom()) => term()
        }

  @spec connect(keyword()) ::
          {:ok, %{docker: String.t(), prefix: [String.t()], network: term()}}
          | {:error, :runtime_unavailable}
  @doc false
  def connect(opts) do
    with executable when is_binary(executable) <- System.find_executable("docker"),
         {:ok, prefix} <- context(opts[:context]) do
      {:ok, %{docker: executable, prefix: prefix, network: opts[:network]}}
    else
      _ -> {:error, :runtime_unavailable}
    end
  end

  @spec image_identity(config(), String.t()) :: {:ok, String.t()} | {:error, :image_unavailable}
  @doc false
  def image_identity(config, image) do
    args = [
      "image",
      "inspect",
      "--format",
      ~S|{{.Id}} {{.Os}} {{with index .Config "Volumes"}}volumes{{else}}no-volumes{{end}}|,
      "--",
      image
    ]

    with {0, info} <- command(config, args),
         [id, "linux", "no-volumes"] <- String.split(info),
         true <- Regex.match?(~r/^sha256:[0-9a-f]{64}$/, id) do
      {:ok, id}
    else
      _ -> {:error, :image_unavailable}
    end
  end

  @spec create(config(), [String.t()], non_neg_integer(), reference() | nil) :: CLI.outcome()
  @doc false
  def create(config, args, timeout, watch),
    do: command(config, ["container", "create" | args], timeout, watch)

  @spec boot(config(), String.t()) :: CLI.outcome()
  @doc false
  def boot(config, name), do: command(config, ["container", "start", name])

  @spec attach(config(), String.t(), non_neg_integer(), reference() | nil) :: CLI.outcome()
  @spec attach(
          config(),
          String.t(),
          non_neg_integer(),
          reference() | nil,
          (binary(), boolean() -> any()) | nil
        ) :: CLI.outcome()
  @doc false
  def attach(config, name, timeout, watch, on_output \\ nil),
    do: command(config, ["container", "start", "--attach", name], timeout, watch, on_output)

  @spec remove(config(), String.t()) :: :ok | {:error, :unknown}
  @doc false
  def remove(config, name) do
    case command(config, ["container", "rm", "--force", "--volumes", name]) do
      {0, _} -> :ok
      _ -> {:error, :unknown}
    end
  end

  @spec absent?(config(), String.t()) :: boolean()
  @doc false
  def absent?(config, name) do
    args = ["container", "ls", "--all", "--filter", "name=^/#{name}$", "--format", "{{.Names}}"]
    command(config, args) == {0, ""}
  end

  @spec running?(config(), String.t()) :: boolean()
  @doc false
  def running?(config, name),
    do:
      command(config, ["container", "inspect", "--format", "{{.State.Running}}", name]) ==
        {0, "true\n"}

  @spec logs(config(), String.t()) :: String.t()
  @doc false
  def logs(config, name) do
    {_, output} = command(config, ["container", "logs", "--tail", "50", name])
    String.replace_invalid(output, "?")
  end

  @spec host_port(term()) :: {:ok, nil}
  @doc false
  def host_port(_), do: {:ok, nil}

  @spec published_port(config(), String.t(), pos_integer(), term()) ::
          {:ok, 1..65_535} | {:error, :preview_port_unavailable}
  @doc false
  def published_port(config, name, guest_port, _) do
    with {0, "127.0.0.1:" <> port} <-
           command(config, ["container", "port", name, "#{guest_port}/tcp"]),
         {port, ""} when port in 1..65_535 <- Integer.parse(String.trim(port)) do
      {:ok, port}
    else
      _ -> {:error, :preview_port_unavailable}
    end
  end

  @spec preview_network(config()) :: :ok | {:error, :private_network_unavailable}
  @doc false
  def preview_network(%{network: network} = config) when is_binary(network) and network != "" do
    if command(config, ["network", "inspect", "--format={{.Driver}}", "--", network]) ==
         {0, "bridge\n"},
       do: :ok,
       else: {:error, :private_network_unavailable}
  end

  def preview_network(_), do: {:error, :private_network_unavailable}

  @spec mount_options() :: String.t()
  @doc false
  def mount_options, do: ",bind-recursive=disabled"

  @spec run_flags() :: [String.t()]
  @doc false
  def run_flags, do: ["--network", "none", "--log-driver", "none"]

  @spec preview_flags(config(), term(), pos_integer()) :: [String.t()]
  @doc false
  def preview_flags(config, _host_port, port) do
    [
      "--network",
      config.network,
      "--publish=127.0.0.1::#{port}/tcp",
      "--env=PORT=#{port}",
      "--log-driver=local",
      "--log-opt=max-size=64k",
      "--log-opt=compress=false",
      "--log-opt=max-file=1"
    ]
  end

  @spec staged_flags() :: [String.t()]
  @doc false
  def staged_flags do
    [
      "--pull=never",
      "--security-opt=no-new-privileges=true",
      "--pids-limit=256",
      "--ipc=none",
      "--tmpfs",
      "/tmp:rw,nosuid,nodev,size=128m,mode=1777"
    ]
  end

  @spec pinned_image(String.t(), String.t()) :: String.t()
  @doc false
  def pinned_image(_image, identity), do: identity

  @spec command(config(), [String.t()]) :: CLI.outcome()
  @spec command(config(), [String.t()], non_neg_integer()) :: CLI.outcome()
  @spec command(config(), [String.t()], non_neg_integer(), reference() | nil) :: CLI.outcome()
  @spec command(
          config(),
          [String.t()],
          non_neg_integer(),
          reference() | nil,
          (binary(), boolean() -> any()) | nil
        ) :: CLI.outcome()
  @doc false
  def command(config, args, timeout \\ @timeout, watch \\ nil, on_output \\ nil),
    do: CLI.run(config.docker, config.prefix ++ args, timeout, watch, on_output: on_output)

  defp context(nil), do: {:ok, []}
  defp context(name) when is_binary(name) and name != "", do: {:ok, ["--context", name]}
  defp context(_), do: {:error, :invalid_runtime_context}
end
