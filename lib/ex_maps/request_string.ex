defmodule ExMaps.RequestString do
  @moduledoc """
  Builds full Google Maps API request URLs, including the API key.

  Kept for compatibility; requests are built by `ExMaps.Request`.

  The scheme and host are always `https://maps.googleapis.com`; the `:protocol` option is
  ignored. As a testing or proxy aid they can be replaced with
  `config :ex_maps, legacy_base_url: "http://localhost:4000"` (scheme, host and optional
  port, no trailing slash).
  """
  alias ExMaps.Request

  @doc deprecated: "Use ExMaps.get_directions/2 or ExMaps.get_distance_matrix/2"
  @doc """
  Builds an encoded request URL for the given coordinates and options.

  The service is inferred from the coordinate keys: `origin`/`destination` selects
  Directions, `origins`/`destinations` selects Distance Matrix. Raises `ArgumentError` when
  `ExMaps.Request.build/3` rejects the input.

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
    query =
      URI.encode_query(params ++ [{"key", Application.get_env(:ex_maps, :api_key)}], :rfc3986)

    base_url() <> path <> "?" <> query
  end

  defp base_url do
    Application.get_env(:ex_maps, :legacy_base_url) || "https://maps.googleapis.com"
  end
end
