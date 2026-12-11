defmodule ExMaps.MainCoordinator do
  @moduledoc """
  Deprecated compatibility shim. No longer part of the supervision tree and starts no
  process; requests run in the calling process through `ExMaps.Executor`.
  """

  @doc false
  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(options),
    do: %{id: __MODULE__, start: {__MODULE__, :start_link, [options]}, type: :supervisor}

  @doc deprecated: "No process is needed; call ExMaps.get_directions/2 or get_distance_matrix/2"
  @doc """
  Returns `:ignore`; kept so existing supervision trees still start.
  """
  @spec start_link(keyword()) :: :ignore
  def start_link(_options \\ []), do: :ignore
end
