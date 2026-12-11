defmodule ExMaps.RequestString do
  @moduledoc false
  alias ExMaps.{HTTP, Request}

  @doc deprecated: "Use ExMaps.get_directions/2 or ExMaps.get_distance_matrix/2"
  @doc """
  Builds an encoded request URL for the given coordinates and options.

  The service is inferred from the coordinate keys: `origin`/`destination` selects
  Directions, `origins`/`destinations` selects Distance Matrix. Raises `ArgumentError` when
  `ExMaps.Request.build/3` rejects the input. The URL always starts with
  `https://maps.googleapis.com` unless `config :ex_maps, :legacy_base_url` replaces it.

  ## Examples

      iex> ExMaps.RequestString.build(%{origin: "Park & Ride", destination: "B"}, [])
      "https://maps.googleapis.com/maps/api/directions/json?origin=Park%20%26%20Ride&destination=B&key=YOUR_API_KEY"

  """
  @spec build(map(), keyword()) :: String.t()
  def build(coordinates, options) do
    case Request.build(Request.infer_service(coordinates), coordinates, options) do
      {:ok, request} -> url(request)
      {:error, reason} -> raise ArgumentError, "invalid ExMaps request: #{inspect(reason)}"
    end
  end

  @doc false
  @spec url(Request.t()) :: String.t()
  def url(%{path: path, params: params}) do
    HTTP.url(path, params, Application.get_env(:ex_maps, :api_key))
  end
end
