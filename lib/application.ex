defmodule ExMaps.Application do
  @moduledoc """
  Application module with supervision tree.

  Starts the `:ex_maps` hackney connection pool used by `ExMaps.HTTP`; its size is
  `config :ex_maps, :max_connections` (default `50`).
  """
  require Logger
  use Application
  alias ExMaps.{Cache, MainCoordinator}

  @default_max_connections 50

  def start(_type, _args) do
    Logger.info("Starting supervision tree for #{inspect(__MODULE__)}")

    children = [
      :hackney_pool.child_spec(:ex_maps,
        max_connections: Application.get_env(:ex_maps, :max_connections, @default_max_connections)
      ),
      MainCoordinator,
      Cache
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: ExMaps.Supervisor)
  end
end
