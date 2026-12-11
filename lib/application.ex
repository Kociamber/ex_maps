defmodule ExMaps.Application do
  @moduledoc false
  use Application
  alias ExMaps.Cache

  @default_max_connections 50
  @pool_idle_timeout 15_000

  def start(_type, _args) do
    children = [
      {Task.Supervisor, name: ExMaps.TaskSupervisor},
      :hackney_pool.child_spec(:ex_maps, pool_options()),
      Cache
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: ExMaps.Supervisor)
  end

  @doc false
  @spec pool_options() :: [max_connections: term(), timeout: pos_integer()]
  def pool_options do
    [
      max_connections: Application.get_env(:ex_maps, :max_connections, @default_max_connections),
      timeout: @pool_idle_timeout
    ]
  end
end
