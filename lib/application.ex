defmodule ExMaps.Application do
  @moduledoc """
  Application module with supervision tree.

  Starts `ExMaps.TaskSupervisor`, under which `ExMaps.Executor` runs request tasks, the
  `:ex_maps` hackney connection pool used by `ExMaps.HTTP` (size
  `config :ex_maps, :max_connections`, default `50`) and `ExMaps.Cache`.
  """
  require Logger
  use Application
  alias ExMaps.Cache

  @default_max_connections 50

  def start(_type, _args) do
    Logger.info("Starting supervision tree for #{inspect(__MODULE__)}")

    children = [
      {Task.Supervisor, name: ExMaps.TaskSupervisor},
      :hackney_pool.child_spec(:ex_maps,
        max_connections: Application.get_env(:ex_maps, :max_connections, @default_max_connections)
      ),
      Cache
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: ExMaps.Supervisor)
  end
end
