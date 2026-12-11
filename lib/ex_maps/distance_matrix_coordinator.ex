defmodule ExMaps.DistanceMatrixCoordinator do
  @moduledoc false
  alias ExMaps.{Executor, Worker}

  @doc false
  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(options), do: %{id: __MODULE__, start: {__MODULE__, :start_link, [options]}}

  @doc deprecated: "No process is needed; call ExMaps.get_distance_matrix/2"
  @doc """
  Returns `:ignore`; kept so existing supervision trees still start.
  """
  @spec start_link(keyword()) :: :ignore
  def start_link(_options \\ []), do: :ignore

  @doc deprecated: "Use ExMaps.get_distance_matrix/2"
  @doc """
  Same as `ExMaps.get_distance_matrix/2`.
  """
  @spec spawn_workers([map()], keyword()) :: [Worker.result() | Executor.error()]
  def spawn_workers(coordinates, options) do
    Executor.run(coordinates, &Worker.get_results(:distance_matrix, &1, options), options)
  end
end
