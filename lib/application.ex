defmodule ExMaps.Application do
  @moduledoc false
  use Application
  alias ExMaps.Cache

  @default_max_connections 50

  def start(_type, _args) do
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
