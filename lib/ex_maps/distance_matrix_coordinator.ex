defmodule ExMaps.DistanceMatrixCoordinator do
  @moduledoc """
  Deprecated compatibility shim; use `ExMaps.get_distance_matrix/2`.

  No process is started any more: requests run in the calling process through
  `ExMaps.Executor`, so calls never queue behind each other.
  """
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
