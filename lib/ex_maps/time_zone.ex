defmodule ExMaps.TimeZone do
  @moduledoc """
  A client for the Google Maps [Time Zone API](https://developers.google.com/maps/documentation/timezone)
  (`maps/api/timezone/json`): `time_zone/2` returns the time zone of a location and its UTC
  and daylight saving offsets at a given time.

  Enable "Time Zone API" for the project of your API key. A call sends at most one
  request, billed under the Time Zone SKU (Essentials, 10,000 free requests per month); see
  [Time Zone API usage and billing](https://developers.google.com/maps/documentation/timezone/usage-and-billing).

  ## Configuration

      config :ex_maps, api_key: System.fetch_env!("GOOGLE_MAPS_API_KEY")

    * `:api_key` - the same key as for the other functions, sent as the `key` query parameter
      as the maps.googleapis.com web services require
    * `:legacy_base_url` - replaces the maps.googleapis.com base URL; a testing or proxy aid,
      without a trailing slash
    * `:timeout`, `:recv_timeout`, `:connect_timeout` and `:max_connections` are shared with
      the other functions; Time Zone uses the maps.googleapis.com connection pool

  ## Execution

  Each call sends at most one request from one supervised process and waits for it at most
  `:timeout` milliseconds (the `timeout:` option, else `config :ex_maps, :timeout`, default
  `15_000`).
  Nothing is cached and nothing is retried.

  ## Results

  A successful call returns the decoded JSON as Google sent it, with string keys. Its
  `"status"` is `"OK"` with `"timeZoneId"`, `"timeZoneName"`, `"rawOffset"` and `"dstOffset"`
  (offsets in seconds), or `"ZERO_RESULTS"` when the location has no time zone, for example
  open water; both are `{:ok, map}`.

  ## Errors

  A failed call returns `{:error, %ExMaps.Error{}}`. An error `"status"` in an HTTP 200 body
  has `http_status: 200` and `google_status` set: `"INVALID_REQUEST"` is `:bad_request`,
  `"REQUEST_DENIED"` and `"OVER_DAILY_LIMIT"` are `:permission_denied`, `"OVER_QUERY_LIMIT"`
  is `:rate_limited` and `"UNKNOWN_ERROR"` is `:server_error`. Google's `errorMessage` is
  passed through as `:message`. The other reasons are those of `ExMaps.Routes`, see
  `t:ExMaps.Error.reason/0`.
  """

  alias ExMaps.{Error, Execution, HTTP, StatusResponse}
  alias ExMaps.TimeZone.Request

  @ok_statuses ["OK", "ZERO_RESULTS"]

  @typedoc """
  A `{latitude, longitude}` pair of numbers.
  """
  @type lat_lng :: {number(), number()}

  @typedoc """
  A `time_zone/2` option.
  """
  @type option ::
          {:timestamp, DateTime.t() | non_neg_integer()}
          | {:language, String.t()}
          | {:timeout, pos_integer()}

  @doc """
  Returns the time zone at a `{latitude, longitude}` pair.

  Options (an absent option is not sent unless stated; `nil` is invalid):

    * `:timestamp` - a `DateTime` or a non-negative integer of Unix seconds, the time for
      which Google computes the daylight saving offset; defaults to the current time,
      `System.os_time(:second)`
    * `:language` - the language of `"timeZoneName"`, for example `"pl"`
    * `:timeout` - a positive integer, the maximum time for the call in milliseconds; defaults
      to `config :ex_maps, :timeout` or `15_000`

  Anything other than a pair of numbers is an `:invalid_input` error with
  `{:invalid_request, :expected_location}`; numbers out of range have
  `{:invalid_request, :invalid_coordinates}`, and a `DateTime` before 1970 or a negative
  integer has `{:invalid_option, :timestamp}`. Nothing is sent then.

  ## Examples

      iex> ExMaps.TimeZone.time_zone({39.603481, -119.682251}, timestamp: -1)
      {:error, %ExMaps.Error{reason: :invalid_input, details: {:invalid_option, :timestamp}, message: "invalid value for option :timestamp"}}

  A request to Google:

      ExMaps.TimeZone.time_zone({39.603481, -119.682251}, timestamp: ~U[2012-03-07 23:00:00Z])
      #=> {:ok, %{"status" => "OK", "timeZoneId" => "America/Los_Angeles", "rawOffset" => -28800, "dstOffset" => 0, ...}}

  """
  @spec time_zone(lat_lng(), [option()]) :: {:ok, map()} | {:error, Error.t()}
  def time_zone(location, opts \\ []),
    do: Execution.call(opts, &Request.time_zone(location, &1), &send_request/1)

  defp send_request(%{path: path, params: params}),
    do: path |> HTTP.get(params) |> StatusResponse.classify(@ok_statuses)
end
