defmodule ExMaps.Geocoding do
  @moduledoc """
  A client for the Google Maps [Geocoding API](https://developers.google.com/maps/documentation/geocoding)
  (v3, `maps/api/geocode/json`): `geocode/2` (address to coordinates), `reverse_geocode/2`
  (coordinates to addresses) and `geocode_place/2` (place ID to address).

  Enable "Geocoding API" for the project of your API key. A call sends at most one
  request, billed under the Geocoding SKU (Essentials); see
  [Geocoding API usage and billing](https://developers.google.com/maps/documentation/geocoding/usage-and-billing).

  ## Configuration

      config :ex_maps, api_key: System.fetch_env!("GOOGLE_MAPS_API_KEY")

    * `:api_key` - the same key as for the other functions, sent as the `key` query parameter
      as the maps.googleapis.com web services require
    * `:legacy_base_url` - replaces the maps.googleapis.com base URL; a testing or proxy aid,
      without a trailing slash
    * `:timeout`, `:recv_timeout`, `:connect_timeout` and `:max_connections` are shared with
      the other functions; Geocoding uses the maps.googleapis.com connection pool

  ## Execution

  Each call sends at most one request from one supervised process and waits for it at most
  `:timeout` milliseconds (the `timeout:` option, else `config :ex_maps, :timeout`, default
  `15_000`).
  Nothing is cached and nothing is retried.

  ## Results

  A successful call returns the decoded JSON as Google sent it, with string keys. Its
  `"status"` is `"OK"`, or `"ZERO_RESULTS"` with empty `"results"` when nothing matched;
  both are `{:ok, map}`.

  ## Errors

  A failed call returns `{:error, %ExMaps.Error{}}`. An error `"status"` in an HTTP 200 body
  has `http_status: 200` and `google_status` set: `"INVALID_REQUEST"` is `:bad_request`,
  `"REQUEST_DENIED"` and `"OVER_DAILY_LIMIT"` are `:permission_denied`, `"OVER_QUERY_LIMIT"`
  is `:rate_limited` and `"UNKNOWN_ERROR"` is `:server_error`. Google's `error_message` is
  passed through as `:message` and may quote request values such as addresses. The other
  reasons are those of `ExMaps.Routes`, see `t:ExMaps.Error.reason/0`.

  ## Caching

  Google's terms allow keeping `"place_id"` values indefinitely, and latitude and longitude
  values for at most 30 consecutive days; see
  [Geocoding API policies](https://developers.google.com/maps/documentation/geocoding/policies).
  ExMaps caches nothing.
  """

  alias ExMaps.{Error, Execution, HTTP, StatusResponse}
  alias ExMaps.Geocoding.Request

  @ok_statuses ["OK", "ZERO_RESULTS"]

  @typedoc """
  A `{latitude, longitude}` pair of numbers.
  """
  @type lat_lng :: {number(), number()}

  @typedoc """
  A component filter: `:postal_code` and `:country` restrict the results, the others only
  bias them.
  """
  @type component ::
          {:postal_code | :country | :route | :locality | :administrative_area, String.t()}

  @typedoc """
  The precision of a reverse or place geocoding result.
  """
  @type location_type :: :rooftop | :range_interpolated | :geometric_center | :approximate

  @typedoc """
  A `geocode/2` option.
  """
  @type geocode_option ::
          {:components, [component(), ...]}
          | {:bounds, {lat_lng(), lat_lng()}}
          | {:language, String.t()}
          | {:region, String.t()}
          | {:timeout, pos_integer()}

  @typedoc """
  A `reverse_geocode/2` and `geocode_place/2` option.
  """
  @type reverse_geocode_option ::
          {:result_type, [String.t(), ...]}
          | {:location_type, [location_type(), ...]}
          | {:language, String.t()}
          | {:region, String.t()}
          | {:timeout, pos_integer()}

  @doc """
  Geocodes `address`, a non-empty string, or `nil` to search by `:components` only.

  Options (an absent option is not sent and Google applies its default; `nil` is invalid):

    * `:components` - a non-empty keyword list of `:postal_code`, `:country`, `:route`,
      `:locality` and `:administrative_area` strings without `|` or `:`, sent in the given
      order; `:postal_code`, `:country` and `:route` at most once each. `:postal_code` and
      `:country` restrict the results, the others only bias them
    * `:bounds` - `{{south_west_lat, south_west_lng}, {north_east_lat, north_east_lng}}`, a
      viewport that biases the results
    * `:language` - the language of the results, for example `"pl"`
    * `:region` - a region code that biases the results, for example `"pl"`
    * `:timeout` - a positive integer, the maximum time for the call in milliseconds; defaults
      to `config :ex_maps, :timeout` or `15_000`

  `nil` without `:components`, or an empty string, is an `:invalid_input` error with
  `{:invalid_request, :expected_address_or_components}`, and nothing is sent.

  ## Examples

      iex> ExMaps.Geocoding.geocode(nil, language: "pl")
      {:error, %ExMaps.Error{reason: :invalid_input, details: {:invalid_request, :expected_address_or_components}, message: "expected a non-empty address string, or nil with the :components option"}}

  A request to Google:

      ExMaps.Geocoding.geocode("Plac Defilad 1, Warszawa", components: [country: "PL"])
      #=> {:ok, %{"status" => "OK", "results" => [%{"place_id" => "ChIJ...", "geometry" => ...}]}}

  """
  @spec geocode(String.t() | nil, [geocode_option()]) :: {:ok, map()} | {:error, Error.t()}
  def geocode(address, opts \\ []),
    do: Execution.call(opts, &Request.geocode(address, &1), &send_request/1)

  @doc """
  Finds the addresses at a `{latitude, longitude}` pair.

  Options (an absent option is not sent; `nil` is invalid):

    * `:result_type` - a non-empty list of address types, for example
      `["street_address", "locality"]`, that filters the results
    * `:location_type` - a non-empty list of `:rooftop`, `:range_interpolated`,
      `:geometric_center` and `:approximate` that filters the results
    * `:language`, `:region`, `:timeout` - as for `geocode/2`

  Anything other than a pair of numbers is an `:invalid_input` error with
  `{:invalid_request, :expected_location}`; numbers out of range have
  `{:invalid_request, :invalid_coordinates}`.

  A request to Google:

      ExMaps.Geocoding.reverse_geocode({52.2297, 21.0122}, result_type: ["street_address"])
      #=> {:ok, %{"status" => "OK", "results" => [%{"formatted_address" => "...", ...}]}}

  """
  @spec reverse_geocode(lat_lng(), [reverse_geocode_option()]) ::
          {:ok, map()} | {:error, Error.t()}
  def reverse_geocode(lat_lng, opts \\ []),
    do: Execution.call(opts, &Request.reverse_geocode(lat_lng, &1), &send_request/1)

  @doc """
  Finds the address of a place ID, for example one returned by `geocode/2`.

  `place_id` is a non-empty string of letters, digits, `_` and `-`; anything else is an
  `:invalid_input` error with `{:invalid_request, :expected_place_id}`. The options are those
  of `reverse_geocode/2`.

  A request to Google:

      ExMaps.Geocoding.geocode_place("ChIJd8BlQ2BZwokRAFUEcm_qrcA", language: "en")
      #=> {:ok, %{"status" => "OK", "results" => [%{"formatted_address" => "...", ...}]}}

  """
  @spec geocode_place(String.t(), [reverse_geocode_option()]) ::
          {:ok, map()} | {:error, Error.t()}
  def geocode_place(place_id, opts \\ []),
    do: Execution.call(opts, &Request.geocode_place(place_id, &1), &send_request/1)

  defp send_request(%{path: path, params: params}),
    do: path |> HTTP.get(params) |> StatusResponse.classify(@ok_statuses)
end
