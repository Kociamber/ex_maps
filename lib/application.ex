defmodule ExMaps.Application do
  @moduledoc false
  use Application
  alias ExMaps.Cache

  @default_max_connections 50
  @default_connect_timeout 5_000
  @pool_idle_timeout 15_000

  def start(_type, _args) do
    children = [
      {Task.Supervisor, name: ExMaps.TaskSupervisor},
      {Finch, finch_options()},
      Cache
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: ExMaps.Supervisor)
  end

  @doc false
  @spec finch_options() :: [name: ExMaps.Finch, pools: %{default: keyword()}]
  def finch_options do
    [
      name: ExMaps.Finch,
      pools: %{
        default: [
          size: Application.get_env(:ex_maps, :max_connections, @default_max_connections),
          count: 1,
          conn_max_idle_time: @pool_idle_timeout,
          conn_opts: [
            transport_opts: [
              timeout: Application.get_env(:ex_maps, :connect_timeout, @default_connect_timeout)
            ]
          ]
        ]
      }
    ]
  end
end
