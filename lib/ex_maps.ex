defmodule ExMaps do
  @moduledoc """
  Elixir client for Google Maps Platform web services.

  | Module | Google API |
  |---|---|
  | `ExMaps.Routes` | Routes API: routes, route matrices and batches of routes |
  | `ExMaps.Places` | Places API (New): text and nearby search, details, autocomplete, photos |
  | `ExMaps.Geocoding` | Geocoding API: forward, reverse and place ID geocoding |
  | `ExMaps.Elevation` | Elevation API: points and paths |
  | `ExMaps.TimeZone` | Time Zone API |
  | `ExMaps` (this module) | the legacy Directions and Distance Matrix APIs, see "Legacy functions" |

  Every call to Google returns `{:ok, decoded_json}` or `{:error, %ExMaps.Error{}}`; the list
  functions return one such result per request, in input order.

  ## Configuration

      # config/runtime.exs
      config :ex_maps, api_key: System.fetch_env!("GOOGLE_MAPS_API_KEY")

  Enable the APIs you call in the key's Google Cloud project. All keys but `:api_key` are
  optional:

  | Key | Default | Meaning |
  |---|---|---|
  | `:api_key` | none | A string or a charlist, read on every call. `nil`, `""` or `~c""` is a `:missing_api_key` error, any other term `:invalid_config`; nothing is sent then. The key never appears in results or ExMaps logs |
  | `:timeout` | `15_000` | Milliseconds one call, or one request of a list call, may take; a positive integer |
  | `:max_concurrency` | `10` | Requests of one list call in flight (`get_directions/2`, `get_distance_matrix/2`, `ExMaps.Routes.compute_routes_batch/2`); a positive integer |
  | `:recv_timeout` | `10_000` | Milliseconds to wait for data from Google |
  | `:connect_timeout` | `5_000` | Milliseconds to open a connection (read when `:ex_maps` starts) and to wait for a free pool connection (read on every call) |
  | `:max_connections` | `50` | Size of each connection pool, one per Google host (maps, routes, places); read when `:ex_maps` starts, and an invalid value stops it from starting |
  | `:legacy_base_url` | `"https://maps.googleapis.com"` | Base URL of the legacy functions, Geocoding, Elevation and Time Zone |
  | `:routes_base_url` | `"https://routes.googleapis.com"` | Base URL of `ExMaps.Routes` |
  | `:places_base_url` | `"https://places.googleapis.com"` | Base URL of `ExMaps.Places` |

  The base URLs are a testing or proxy aid: scheme, host and optional port, without a trailing
  slash. An invalid `:timeout` or `:max_concurrency` is an `:invalid_config` error and nothing
  is sent.

  ## Legacy functions

  > #### Deprecated in the docs {: .warning}
  >
  > `get_directions/2` and `get_distance_matrix/2` call the Directions and Distance Matrix
  > APIs, which Google lists as [Legacy](https://developers.google.com/maps/legacy): they
  > cannot be enabled for new Google Cloud projects since October 2026, and existing projects
  > remain supported. ExMaps keeps both functions in 2.x without a compile warning. New code
  > should use `ExMaps.Routes`; see the "Migrating to Routes" and "Upgrading to 2.0" guides.

  Every legacy function takes a list of request items and returns one result per item, in
  input order. Items run in supervised tasks started from the calling process: at most
  `:max_concurrency` at a time, each for at most `:timeout` milliseconds. A slow or crashing
  item returns an error for that item only.

  A result is `{:ok, map}` with the decoded Google JSON map when its `"status"` is `"OK"` or
  `"ZERO_RESULTS"`, otherwise `{:error, %ExMaps.Error{}}`, see `t:result/0`. The options are
  described in `t:option/0`.

  ExMaps does not check Google's legacy limits locally; Google rejects requests that exceed
  them, for example more than 25 waypoints per Directions request, more than 25 origins or 25
  destinations or 100 elements per Distance Matrix request, or URLs over 16,384 characters.
  See [Directions](https://developers.google.com/maps/documentation/directions/get-directions)
  and [Distance Matrix usage and billing](https://developers.google.com/maps/documentation/distance-matrix/usage-and-billing).

  ## Operational notes

  ### Caching terms

  ExMaps stores nothing and never retries. If you store results yourself, Google's terms
  restrict it. In short, at the time of writing: place IDs may be kept indefinitely, latitude
  and longitude values for at most 30 consecutive days, and Places photo names must not be
  cached (they expire). Other content, such as routes, durations and distances, should not be
  pre-fetched, stored or cached except as the terms expressly permit. This is not legal advice;
  see the [Terms of Service](https://cloud.google.com/maps-platform/terms), the
  [Service Specific Terms](https://cloud.google.com/maps-platform/terms/maps-service-terms) and
  the policies page of each API.

  ### Telemetry and the API key

  ExMaps sends every request through its own Finch instance, `ExMaps.Finch`. Finch emits
  `[:finch, ...]` telemetry events whose metadata contains the request: the URL with `key=` for
  the maps.googleapis.com services (the legacy functions, Geocoding, Elevation, Time Zone;
  Google's protocol puts the key there) and the `x-goog-api-key` header for Routes and Places.
  A handler that records Finch requests, for example an OpenTelemetry Finch instrumentation,
  can therefore record the key. Skip or scrub events whose `metadata.name` is `ExMaps.Finch`.

  ### Global Req options

  `config :req, :default_options` applies to ExMaps requests for every Req option ExMaps does
  not set itself. ExMaps always sets `retry: false`, `redirect: false`, `decode_body: false`,
  `compressed: false`, `http_errors: :return`, `receive_timeout` and its Finch pool, so those
  cannot be overridden; others, such as `plug:`, `params:` or `headers:`, would change every
  ExMaps request. ExMaps does not support global Req defaults: pass such options to your own
  Req calls instead of `:default_options`.
  """
  alias ExMaps.{Execution, Legacy, Worker}

  @execution_keys [:timeout, :max_concurrency]

  @typedoc """
  Format of the response. Only `:json` is supported; `:xml` returns an `:invalid_input` error
  with `{:invalid_option, :output_format}` without sending a request.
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
    * `:timeout` - milliseconds one item may take before it returns a `:timeout` error,
      default `config :ex_maps, :timeout` or `15_000`.
    * `:output_format` - `:json`; `:xml` is rejected.
    * `:protocol` - ignored.

  Invalid options return `{:error, %ExMaps.Error{reason: :invalid_input}}` and no request is
  sent. The checks run in this order, and the first that fails decides the result:

    1. Options that are not a list: every item returns
       `{:invalid_request, :expected_keyword_options}`.
    2. In a keyword list, `:max_concurrency` or `:timeout` that is not a positive integer or is
       given more than once: every item returns `{:invalid_option, key}`.
    3. An invalid `config :ex_maps, :max_concurrency` or `:timeout`: every item returns
       `{:error, %ExMaps.Error{reason: :invalid_config}}` with `{:invalid_config, key}`.
    4. Each item on its own: a malformed item returns its shape error; a well-shaped item
       returns `{:invalid_request, :expected_keyword_options}` when the options are a list but
       not a keyword list, `{:unknown_option, key}` for an unsupported key and
       `{:invalid_option, key}` for an invalid value.

  For example, `get_directions([valid_item, %{bad: 1}], [1])` returns
  `{:invalid_request, :expected_keyword_options}` for the first item and
  `{:invalid_request, :expected_origin_and_destination}` for the second.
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
          | {:output_format, output_format()}
          | {:protocol, protocol()}

  @type options :: [option()]

  @typedoc """
  The result of one request item: `{:ok, map}` with the decoded Google JSON map, or
  `{:error, %ExMaps.Error{}}`.

  `"OK"` and `"ZERO_RESULTS"` (no route) are successes; any other `"status"` in a 200 response
  is an error with `http_status: 200` and `google_status` set to the status. Distance Matrix
  element statuses stay inside the map. See `ExMaps.Error` for the reasons.
  """
  @type result :: {:ok, map()} | {:error, ExMaps.Error.t()}

  @doc """
  Returns directions for every `%{origin: waypoint, destination: waypoint}` item.

  `coordinates` must be a list; any other term raises `FunctionClauseError`.

  ## Examples

      iex> ExMaps.get_directions([%{origin: "Warsaw", destination: "Amsterdam"}], units: :metric)
      [{:ok, %{"geocoded_waypoints" => ..., "status" => "OK"}}]

  """
  @doc deprecated: "Use ExMaps.Routes.compute_routes/2 (see the Migrating to Routes guide)"
  @spec get_directions(coordinates(), options()) :: [result()]
  def get_directions(coordinates, options \\ []) when is_list(coordinates),
    do: run(:directions, coordinates, options)

  @doc """
  Returns travel distances and times for every `%{origins: [waypoint], destinations: [waypoint]}`
  item.

  `matrix_coordinates` must be a list; any other term raises `FunctionClauseError`.

  ## Examples

      iex> ExMaps.get_distance_matrix([%{origins: ["Warsaw", "Kraków"], destinations: ["Amsterdam", "Utrecht"]}], language: "pl")
      [{:ok, %{"destination_addresses" => ..., "status" => "OK"}}]

  """
  @doc deprecated: "Use ExMaps.Routes.compute_route_matrix/2 (see the Migrating to Routes guide)"
  @spec get_distance_matrix(matrix_coordinates(), options()) :: [result()]
  def get_distance_matrix(matrix_coordinates, options \\ []) when is_list(matrix_coordinates),
    do: run(:distance_matrix, matrix_coordinates, options)

  defp run(_service, [], _options), do: []

  defp run(service, coordinates, options) do
    case execution(options) do
      {:ok, max_concurrency, timeout, request_options} ->
        Execution.run_indexed(
          coordinates,
          &Worker.get_results(service, &1, request_options),
          max_concurrency,
          timeout
        )

      {:error, _error} = error ->
        Enum.map(coordinates, fn _item -> error end)
    end
  end

  defp execution(options) when is_list(options) do
    with {:ok, %{timeout: timeout_option, max_concurrency: max_concurrency_option}, rest} <-
           Execution.split(options, @execution_keys),
         {:ok, timeout} <- Execution.resolve(:timeout, timeout_option),
         {:ok, max_concurrency} <- Execution.resolve(:max_concurrency, max_concurrency_option) do
      {:ok, max_concurrency, timeout, rest}
    end
  end

  defp execution(_options),
    do: Legacy.Response.invalid_input({:invalid_request, :expected_keyword_options})
end
