defmodule ExMaps do
  @moduledoc """
  Client for the Google Maps Directions and Distance Matrix (Legacy) web services.

  Both APIs are Legacy and cannot be enabled for new Google Cloud projects since October
  2026; existing projects remain supported. See the README for the status, configuration,
  the options sent to Google, error terms and limits.

  Every function takes a list of request items and returns one result per item, in input
  order. Items run in supervised tasks started from the calling process: at most
  `:max_concurrency` at a time, each for at most `:timeout` milliseconds. A slow or crashing
  item returns an error for that item only.

  A result is the decoded Google JSON map, whatever its `"status"` (check it), or an error
  tuple, see `t:error/0`. Requests always use HTTPS and the API key never appears in results.

  ## Configuration

      # config/runtime.exs
      config :ex_maps, api_key: System.get_env("MAPS_API_KEY")

  The response cache is off by default. It is enabled with
  `config :ex_maps, :cache, enabled: true, ttl: :timer.minutes(10)`; only results whose
  `"status"` is `"OK"` are stored, for `ttl` milliseconds (default `600_000`).
  """
  alias ExMaps.{Executor, Worker}

  @typedoc """
  Format of the response. Only `:json` is supported; `:xml` returns
  `{:error, :unsupported_output_format}` without sending a request.
  """
  @type output_format :: :json | :xml

  @typedoc """
  Ignored; requests always use HTTPS.
  """
  @type protocol :: :https | :http

  @typedoc """
  An address, a `{latitude, longitude}` pair or a Google place ID.
  """
  @type waypoint :: String.t() | {number(), number()} | %{place_id: String.t()}

  @typedoc """
  An origin of a distance matrix request.
  """
  @type origins :: waypoint()

  @typedoc """
  A destination of a distance matrix request.
  """
  @type destinations :: waypoint()

  @typedoc """
  Lifetime of a cached result in milliseconds.
  """
  @type ttl :: pos_integer()

  @typedoc """
  Items of a directions request.
  """
  @type coordinates :: [%{origin: waypoint(), destination: waypoint()}]

  @typedoc """
  Items of a distance matrix request; both lists must be non-empty.
  """
  @type matrix_coordinates :: [%{origins: [waypoint()], destinations: [waypoint()]}]

  @type mode :: :driving | :walking | :bicycling | :transit
  @type waypoints :: [waypoint() | {:optimize, boolean()}]
  @type alternatives :: boolean()
  @type avoid :: [avoid_value()]
  @type avoid_value :: :tolls | :highways | :ferries | :indoor
  @type language :: String.t()
  @type units :: :metric | :imperial
  @type region :: String.t()
  @type arrival_time :: non_neg_integer() | DateTime.t()
  @type departure_time :: non_neg_integer() | DateTime.t() | :now
  @type traffic_model :: :best_guess | :pessimistic | :optimistic
  @type transit_mode :: :bus | :subway | :train | :tram | :rail
  @type transit_routing_preference :: :less_walking | :fewer_transfers

  @typedoc """
  An option of a call.

  Sent to Google (see the Google docs for the services each applies to):

    * `:mode` - travel mode; Google defaults to driving.
    * `:waypoints` - intermediate waypoints; a `{:optimize, true}` element optimizes their order.
    * `:optimize_waypoints` - `true` optimizes the order of `:waypoints`.
    * `:alternatives` - `true` lets Google return more than one route.
    * `:avoid` - features to avoid.
    * `:language`, `:region` - result language and region bias, non-empty strings.
    * `:units` - unit system of the text fields.
    * `:arrival_time`, `:departure_time` - Unix seconds or a `DateTime`; departure also `:now`.
    * `:traffic_model` - driving with a departure time only.
    * `:transit_mode`, `:transit_routing_preference` - transit only.

  Local to ExMaps, never sent:

    * `:max_concurrency` - items of one call requested at the same time, default
      `config :ex_maps, :max_concurrency` or `10`.
    * `:timeout` - milliseconds one item may take before it returns `{:error, :timeout}`,
      default `config :ex_maps, :timeout` or `15_000`.
    * `:ttl` - milliseconds a successful result stays cached, overriding the configured
      `ttl`; honored only when the cache is enabled.
    * `:output_format` - `:json`; `:xml` is rejected.
    * `:protocol` - ignored.

  An invalid value returns `{:error, {:invalid_option, key}}` for the item (for every item when
  the key is `:max_concurrency` or `:timeout`) and no request is sent. Unknown keys are ignored.
  """
  @type option ::
          {:mode, mode()}
          | {:waypoints, waypoints()}
          | {:optimize_waypoints, boolean()}
          | {:alternatives, alternatives()}
          | {:avoid, avoid()}
          | {:language, language()}
          | {:units, units()}
          | {:region, region()}
          | {:arrival_time, arrival_time()}
          | {:departure_time, departure_time()}
          | {:traffic_model, traffic_model()}
          | {:transit_mode, transit_mode()}
          | {:transit_routing_preference, transit_routing_preference()}
          | {:max_concurrency, pos_integer()}
          | {:timeout, pos_integer()}
          | {:ttl, ttl()}
          | {:output_format, output_format()}
          | {:protocol, protocol()}

  @type options :: [option()]

  @typedoc """
  HTTP status class of a response Google answered with an error status.

  `:bad_request` (400), `:api_key_invalid` (401), `:forbidden` (403), `:not_found` (404),
  `:too_many_requests` (429), `:server_error` (500 and above) or
  `{:unexpected_status, status}` for any other status.
  """
  @type http_error ::
          :bad_request
          | :api_key_invalid
          | :forbidden
          | :not_found
          | :too_many_requests
          | :server_error
          | {:unexpected_status, non_neg_integer()}

  @typedoc """
  Why a request item has no result. No request is sent for the input and configuration errors.

    * `{:invalid_request, reason}` - the item does not match the function or has a latitude
      outside -90..90 or a longitude outside -180..180.
    * `{:invalid_option, key}` - invalid value of a known option.
    * `:unsupported_output_format` - `output_format: :xml`.
    * `{:invalid_config, key}` - invalid `config :ex_maps, :cache`, or an `:api_key` that is
      neither a string nor a charlist.
    * `:missing_api_key` - `config :ex_maps, :api_key` is `nil`, `""` or `~c""`.
    * `{http_error, body}` - Google answered with an error HTTP status; `body` is the raw body.
    * `%Jason.DecodeError{}` - a 200 response whose body is not JSON.
    * `:timeout` - the item took longer than `:timeout`, or the HTTP response timed out.
    * `:worker_crashed` - the item crashed.
    * any other term - a transport error reason, for example `:econnrefused` or `:nxdomain`.
  """
  @type error ::
          {:error,
           {:invalid_request,
            :expected_origin_and_destination
            | :expected_origins_and_destinations
            | :invalid_coordinates}
           | {:invalid_option, atom()}
           | :unsupported_output_format
           | {:invalid_config, :cache | {:cache, :enabled | :ttl} | :api_key}
           | :missing_api_key
           | Jason.DecodeError.t()
           | :timeout
           | :worker_crashed
           | term()}
          | {:error, http_error(), body :: binary()}

  @typedoc """
  The result of one request item: the decoded Google JSON map (with any `"status"`) or an error.
  """
  @type result :: map() | error()

  @doc """
  Returns directions for every `%{origin: waypoint, destination: waypoint}` item.

  When the cache is enabled, a cached `"OK"` result for the same request is returned
  instead of calling Google.

  ## Examples

      iex> ExMaps.get_directions([%{origin: "Warsaw", destination: "Amsterdam"}], units: :metric)
      [%{"geocoded_waypoints" => ..., "status" => "OK"}]

  """
  @spec get_directions(coordinates(), options()) :: [result()]
  def get_directions(coordinates, options \\ []) when is_list(coordinates) do
    Executor.run(coordinates, &Worker.get_results(:directions, &1, options), options)
  end

  @doc """
  Returns travel distances and times for every `%{origins: [waypoint], destinations: [waypoint]}`
  item.

  When the cache is enabled, a cached `"OK"` result for the same request is returned
  instead of calling Google.

  ## Examples

      iex> ExMaps.get_distance_matrix([%{origins: ["Warsaw", "Kraków"], destinations: ["Amsterdam", "Utrecht"]}], language: "pl")
      [%{"destination_addresses" => ..., "status" => "OK"}]

  """
  @spec get_distance_matrix(matrix_coordinates(), options()) :: [result()]
  def get_distance_matrix(matrix_coordinates, options \\ []) do
    Executor.run(
      matrix_coordinates,
      &Worker.get_results(:distance_matrix, &1, options),
      options
    )
  end
end
