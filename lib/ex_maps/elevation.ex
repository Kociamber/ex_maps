defmodule ExMaps.Elevation do
  @moduledoc """
  A client for the Google Maps [Elevation API](https://developers.google.com/maps/documentation/elevation)
  (`maps/api/elevation/json`): `elevation/2` (the elevation at given locations) and
  `elevation_along_path/3` (the elevation at equidistant samples along a path).

  Enable "Elevation API" for the project of your API key. A call sends at most one
  request, billed under the Elevation SKU (Pro, 5,000 free requests per month) whatever the number of points;
  see [Elevation API usage and billing](https://developers.google.com/maps/documentation/elevation/usage-and-billing).

  ## Configuration

      config :ex_maps, api_key: System.fetch_env!("GOOGLE_MAPS_API_KEY")

    * `:api_key` - the same key as for the other functions, sent as the `key` query parameter
      as the maps.googleapis.com web services require
    * `:legacy_base_url` - replaces the maps.googleapis.com base URL; a testing or proxy aid,
      without a trailing slash
    * `:timeout`, `:recv_timeout`, `:connect_timeout` and `:max_connections` are shared with
      the other functions; Elevation uses the maps.googleapis.com connection pool

  ## Limits

  A request takes at most 512 points: more locations in a list are an `:invalid_input` error
  with `{:limit_exceeded, :locations}`, and `samples` is at most 512. Google also limits the
  URL to 16,384 characters. ExMaps checks neither that length nor the number of points in an
  encoded polyline; Google answers such a request with an error. An
  [encoded polyline](https://developers.google.com/maps/documentation/utilities/polylinealgorithm)
  keeps the URL short for many points.

  ## Execution

  Each call sends at most one request from one supervised process and waits for it at most
  `:timeout` milliseconds (the `timeout:` option, else `config :ex_maps, :timeout`, default
  `15_000`).
  Nothing is cached and nothing is retried.

  ## Results

  A successful call returns the decoded JSON as Google sent it, with string keys. Its
  `"status"` is `"OK"` with one entry in `"results"` per point, or `"DATA_NOT_AVAILABLE"` when
  Google has no elevation data for the request; both are `{:ok, map}`.

  ## Errors

  A failed call returns `{:error, %ExMaps.Error{}}`. An error `"status"` in an HTTP 200 body
  has `http_status: 200` and `google_status` set: `"INVALID_REQUEST"` is `:bad_request`,
  `"REQUEST_DENIED"` and `"OVER_DAILY_LIMIT"` are `:permission_denied`, `"OVER_QUERY_LIMIT"`
  is `:rate_limited` and `"UNKNOWN_ERROR"` is `:server_error`. Google's `error_message` is
  passed through as `:message`. The other reasons are those of `ExMaps.Routes`, see
  `t:ExMaps.Error.reason/0`.
  """

  alias ExMaps.Elevation.Request
  alias ExMaps.{Error, Execution, HTTP, StatusResponse}

  @ok_statuses ["OK", "DATA_NOT_AVAILABLE"]

  @typedoc """
  A `{latitude, longitude}` pair of numbers.
  """
  @type lat_lng :: {number(), number()}

  @typedoc """
  A list of `{latitude, longitude}` pairs, or `{:polyline, encoded}` with an
  [encoded polyline](https://developers.google.com/maps/documentation/utilities/polylinealgorithm).
  """
  @type points :: [lat_lng(), ...] | {:polyline, String.t()}

  @typedoc """
  An `elevation/2` and `elevation_along_path/3` option.
  """
  @type option :: {:timeout, pos_integer()}

  @doc """
  Returns the elevation at each of `locations`: a non-empty list of at most 512
  `{latitude, longitude}` pairs, or `{:polyline, encoded}`.

  Options (`nil` is invalid):

    * `:timeout` - a positive integer, the maximum time for the call in milliseconds; defaults
      to `config :ex_maps, :timeout` or `15_000`

  Anything else as `locations` is an `:invalid_input` error with
  `{:invalid_request, :expected_locations}`; numbers out of range have
  `{:invalid_request, :invalid_coordinates}` and more than 512 pairs have
  `{:limit_exceeded, :locations}`. Nothing is sent then.

  ## Examples

      iex> ExMaps.Elevation.elevation([])
      {:error, %ExMaps.Error{reason: :invalid_input, details: {:invalid_request, :expected_locations}, message: "expected a non-empty list of {latitude, longitude} pairs or {:polyline, encoded}"}}

  A request to Google:

      ExMaps.Elevation.elevation([{39.7391536, -104.9847034}])
      #=> {:ok, %{"status" => "OK", "results" => [%{"elevation" => 1608.6, "location" => ..., "resolution" => 4.77}]}}

  """
  @spec elevation(points(), [option()]) :: {:ok, map()} | {:error, Error.t()}
  def elevation(locations, opts \\ []),
    do: Execution.call(opts, &Request.elevation(locations, &1), &send_request/1)

  @doc """
  Returns the elevation at `samples` equidistant points along `path`: a list of at least 2
  `{latitude, longitude}` pairs, or `{:polyline, encoded}`.

  `samples` is an integer within 1..512; anything else is an `:invalid_input` error with
  `{:invalid_request, :invalid_samples}`. A `path` of another shape has
  `{:invalid_request, :expected_path}`, and numbers out of range have
  `{:invalid_request, :invalid_coordinates}`. The options are those of `elevation/2`.

  A request to Google:

      ExMaps.Elevation.elevation_along_path([{36.578581, -118.291994}, {36.23998, -116.83171}], 3)
      #=> {:ok, %{"status" => "OK", "results" => [%{"elevation" => 4411.9, ...}, ...]}}

  """
  @spec elevation_along_path(points(), pos_integer(), [option()]) ::
          {:ok, map()} | {:error, Error.t()}
  def elevation_along_path(path, samples, opts \\ []),
    do: Execution.call(opts, &Request.elevation_along_path(path, samples, &1), &send_request/1)

  defp send_request(%{path: path, params: params}),
    do: path |> HTTP.get(params) |> StatusResponse.classify(@ok_statuses)
end
