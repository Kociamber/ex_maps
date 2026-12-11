defmodule ExMaps.Routes do
  @moduledoc """
  A client for the Google Maps [Routes API](https://developers.google.com/maps/documentation/routes):
  `compute_routes/2` (`computeRoutes`) and `compute_route_matrix/2` (`computeRouteMatrix`).

  The Routes API replaces the legacy Directions and Distance Matrix APIs, and new Google Cloud
  projects must use it. Enable "Routes API" for the project of your API key.

  ## Configuration

      config :ex_maps, api_key: System.fetch_env!("GOOGLE_MAPS_API_KEY")

    * `:api_key` - the same key as for the legacy functions, sent in the `X-Goog-Api-Key`
      header and never in the URL
    * `:routes_base_url` - replaces `https://routes.googleapis.com`; a testing or proxy aid,
      without a trailing slash
    * `:timeout`, `:recv_timeout` and `:connect_timeout` are shared with the legacy functions;
      `:max_connections` sizes one Finch connection pool per Google host, so the Routes API and
      the legacy APIs each get up to `:max_connections` connections

  ## Execution

  Each call sends one request from one supervised process and waits for it at most `:timeout`
  milliseconds (the `timeout:` option, else `config :ex_maps, :timeout`, default `15_000`).
  Nothing is cached and nothing is retried.

  ## Results

  A successful call returns the decoded JSON as Google sent it, with string keys and Google's
  value formats, for example `"duration" => "160s"`. The response field mask decides which
  fields are present: the defaults are small, `fields: ["*"]` returns everything and costs more.

  ## Errors

  A failed call returns `{:error, %ExMaps.Error{}}`. Google's own `error.message` and
  `error.details` are passed through as `:message` and `:details`; Google may quote request
  values such as addresses in them.

  | `reason` | When | Request sent | Retry? |
  |---|---|---|---|
  | `:invalid_input` | the request or an option is invalid | no | no |
  | `:invalid_config` | `config :ex_maps, :api_key` is not a string or a charlist, or `config :ex_maps, :timeout` is not a positive integer | no | no |
  | `:missing_api_key` | no API key is configured | no | no |
  | `:bad_request` | HTTP 400, for example an invalid argument or an invalid API key | yes | no |
  | `:unauthenticated` | HTTP 401 | yes | no |
  | `:permission_denied` | HTTP 403, for example a missing key or the Routes API not enabled | yes | no |
  | `:not_found` | HTTP 404 | yes | no |
  | `:rate_limited` | HTTP 429, a quota was exceeded | yes | yes |
  | `:server_error` | HTTP 500 and above | yes | yes |
  | `:unexpected_status` | any other status that is not 200, including 3xx (redirects are not followed) | yes | no |
  | `:invalid_response` | HTTP 200 with a body that is not JSON or not of the expected shape | yes | no |
  | `:transport` | the connection failed, the pool had no free connection within `:connect_timeout`, or Google did not answer within `:recv_timeout` | attempted | yes |
  | `:timeout` | the call did not finish within `:timeout` | attempted | yes |
  | `:worker_crashed` | the request process crashed | maybe | no |

  ## Cost

  Some options move a request to a more expensive SKU: 11 to 25 `:intermediates`,
  `optimize_waypoint_order: true` and `routing_preference: :traffic_aware` or
  `:traffic_aware_optimal` are billed as Pro; `travel_mode: :two_wheeler` and toll calculation
  as Enterprise. The matrix is billed per element (origins x destinations). See
  [Routes API usage and billing](https://developers.google.com/maps/documentation/routes/usage-and-billing).
  """

  alias ExMaps.{Error, Executor, HTTP}
  alias ExMaps.Routes.{Request, Response}

  @default_timeout 15_000

  @typedoc """
  A `compute_routes/2` request.
  """
  @type routes_request :: %{origin: ExMaps.waypoint(), destination: ExMaps.waypoint()}

  @typedoc """
  A `compute_route_matrix/2` request.
  """
  @type matrix_request :: %{
          origins: [ExMaps.waypoint(), ...],
          destinations: [ExMaps.waypoint(), ...]
        }

  @typedoc """
  The mode of travel.
  """
  @type travel_mode :: :drive | :walk | :bicycle | :two_wheeler | :transit

  @typedoc """
  How traffic is taken into account; only with `:drive` or `:two_wheeler`.
  """
  @type routing_preference :: :traffic_unaware | :traffic_aware | :traffic_aware_optimal

  @typedoc """
  A road feature to avoid.
  """
  @type route_modifier ::
          {:avoid_tolls | :avoid_highways | :avoid_ferries | :avoid_indoor, boolean()}

  @typedoc """
  A `DateTime` or Unix seconds.
  """
  @type time :: DateTime.t() | non_neg_integer()

  @typedoc """
  The traffic model; only with `routing_preference: :traffic_aware_optimal` and `:drive`.
  """
  @type traffic_model :: :best_guess | :pessimistic | :optimistic

  @typedoc """
  A mode of public transport.
  """
  @type transit_mode :: :bus | :subway | :train | :light_rail | :rail

  @typedoc """
  A public transport preference; only with `travel_mode: :transit`.
  """
  @type transit_preference ::
          {:allowed_travel_modes, [transit_mode(), ...]}
          | {:routing_preference, :less_walking | :fewer_transfers}

  @typedoc """
  The unit system of displayed values.
  """
  @type units :: :metric | :imperial

  @typedoc """
  A `compute_route_matrix/2` option.
  """
  @type matrix_option ::
          {:travel_mode, travel_mode()}
          | {:routing_preference, routing_preference()}
          | {:route_modifiers, [route_modifier()]}
          | {:departure_time, time()}
          | {:arrival_time, time()}
          | {:traffic_model, traffic_model()}
          | {:transit_preferences, [transit_preference()]}
          | {:units, units()}
          | {:language_code, String.t()}
          | {:region_code, String.t()}
          | {:fields, [String.t(), ...]}
          | {:timeout, pos_integer()}

  @typedoc """
  A `compute_routes/2` option.
  """
  @type routes_option ::
          matrix_option()
          | {:intermediates, [ExMaps.waypoint()]}
          | {:optimize_waypoint_order, boolean()}
          | {:compute_alternative_routes, boolean()}

  @typedoc """
  One decoded `computeRouteMatrix` element.
  """
  @type element :: map()

  @doc """
  Computes a route from `%{origin: waypoint, destination: waypoint}` with one request.

  A waypoint is a non-empty address string, a `{latitude, longitude}` pair of numbers or
  `%{place_id: id}`.

  Options (an absent option is not sent and Google applies its default; `nil` is invalid):

    * `:travel_mode` - `:drive`, `:walk`, `:bicycle`, `:two_wheeler` or `:transit`
    * `:routing_preference` - `:traffic_unaware`, `:traffic_aware` or `:traffic_aware_optimal`;
      only with `:drive` or `:two_wheeler`
    * `:intermediates` - a list of at most 25 waypoints; not with `:transit`
    * `:optimize_waypoint_order` - boolean; not with `:traffic_aware_optimal`
    * `:compute_alternative_routes` - boolean; not with intermediates
    * `:route_modifiers` - keyword list of `:avoid_tolls`, `:avoid_highways`, `:avoid_ferries`
      (`:drive` and `:two_wheeler` only) and `:avoid_indoor` (`:walk` only) booleans
    * `:departure_time`, `:arrival_time` - `DateTime` or Unix seconds, sent in UTC truncated to
      seconds; not both, and `:arrival_time` only with `:transit`
    * `:traffic_model` - `:best_guess`, `:pessimistic` or `:optimistic`; only with
      `:traffic_aware_optimal` and `:drive`
    * `:transit_preferences` - keyword list of `:allowed_travel_modes` (a non-empty list of
      `:bus`, `:subway`, `:train`, `:light_rail`, `:rail`) and `:routing_preference`
      (`:less_walking` or `:fewer_transfers`); only with `:transit`
    * `:units` - `:metric` or `:imperial`
    * `:language_code`, `:region_code` - non-empty strings
    * `:fields` - a non-empty list of response field paths replacing the default mask
      `routes.duration,routes.distanceMeters,routes.polyline.encodedPolyline`; `"*"` is
      accepted but returns every field and costs more
    * `:timeout` - a positive integer, the maximum time for the call in milliseconds; defaults
      to `config :ex_maps, :timeout` or `15_000`

  With `optimize_waypoint_order: true`, `routes.optimizedIntermediateWaypointIndex` is
  appended to the mask unless it is already covered. Past departure times and the transit
  time window are not checked locally; Google enforces them.

  Returns `{:ok, map}` with the decoded response. `{:ok, %{}}` means that no route was found.
  Errors are `{:error, %ExMaps.Error{}}`, see "Errors" in the module documentation.

  ## Examples

      iex> ExMaps.Routes.compute_routes(%{origin: "A", destination: "B"}, mode: :driving)
      {:error, %ExMaps.Error{reason: :invalid_input, details: {:unknown_option, :mode}, message: "unknown option :mode"}}

  A request to Google:

      case ExMaps.Routes.compute_routes(
             %{origin: "Park & Ride, Łódź", destination: {52.2297, 21.0122}},
             travel_mode: :drive,
             intermediates: ["Skierniewice"],
             route_modifiers: [avoid_tolls: true],
             language_code: "pl",
             units: :metric
           ) do
        {:ok, %{"routes" => [route | _]}} -> {:ok, route["duration"], route["distanceMeters"]}
        {:ok, %{}} -> :no_route
        {:error, %ExMaps.Error{reason: reason}} -> {:error, reason}
      end
      #=> {:ok, "5630s", 137412}

  """
  @spec compute_routes(routes_request(), [routes_option()]) :: {:ok, map()} | {:error, Error.t()}
  def compute_routes(request, opts \\ []) do
    with {:ok, timeout_option, builder_opts} <- split_timeout(opts),
         {:ok, built} <- Request.compute_routes(request, builder_opts),
         {:ok, timeout} <- effective_timeout(timeout_option) do
      run(built, timeout, &Response.routes/1)
    end
  end

  @doc """
  Computes the routes between every origin and every destination with one request.

  The request is `%{origins: [waypoint, ...], destinations: [waypoint, ...]}`. The options are
  the `compute_routes/2` options except `:intermediates`, `:optimize_waypoint_order` and
  `:compute_alternative_routes`, with the same rules. `:route_modifiers` is sent with every
  origin; Google's documentation is contradictory on whether the matrix honours it.

  The request may have at most 625 elements (origins x destinations), or 100 with `:transit`
  or `:traffic_aware_optimal`, and at most 50 origins and destinations given as an address or
  place ID. The default mask is
  `originIndex,destinationIndex,status,condition,distanceMeters,duration`; `originIndex`,
  `destinationIndex` and `status` are appended to a `:fields` mask unless already present.

  Returns `{:ok, elements}` with one decoded map per element. Google returns the elements in
  any order; they are sorted by `"originIndex"` and then `"destinationIndex"` (the positions
  in `origins` and `destinations`), and a missing index, which Google omits when it is `0`, is
  set to `0`. Nothing else is changed. To read an element:

    * `"condition"` is `"ROUTE_EXISTS"` or `"ROUTE_NOT_FOUND"`
    * `"status"` absent or `%{}` means the element is OK; `%{"code" => code, "message" => message}`
      means that element failed, and the other elements are still returned

  An error for the whole call is `{:error, %ExMaps.Error{}}`, see "Errors" in the module
  documentation.

  ## Examples

      iex> ExMaps.Routes.compute_route_matrix(%{origins: [], destinations: ["B"]})
      {:error, %ExMaps.Error{reason: :invalid_input, details: {:invalid_request, :expected_origins_and_destinations}, message: "expected %{origins: [waypoint, ...], destinations: [waypoint, ...]}"}}

  A request to Google:

      ExMaps.Routes.compute_route_matrix(
        %{origins: ["Warszawa", {51.7592, 19.456}], destinations: ["Kraków"]},
        travel_mode: :drive
      )
      #=> {:ok,
      #=>  [
      #=>    %{"originIndex" => 0, "destinationIndex" => 0, "status" => %{},
      #=>      "condition" => "ROUTE_EXISTS", "distanceMeters" => 294_120, "duration" => "10800s"},
      #=>    %{"originIndex" => 1, "destinationIndex" => 0, "status" => %{},
      #=>      "condition" => "ROUTE_EXISTS", "distanceMeters" => 271_350, "duration" => "9900s"}
      #=>  ]}

  """
  @spec compute_route_matrix(matrix_request(), [matrix_option()]) ::
          {:ok, [element()]} | {:error, Error.t()}
  def compute_route_matrix(request, opts \\ []) do
    with {:ok, timeout_option, builder_opts} <- split_timeout(opts),
         {:ok, built} <- Request.compute_route_matrix(request, builder_opts),
         {:ok, timeout} <- effective_timeout(timeout_option) do
      run(built, timeout, &Response.matrix/1)
    end
  end

  defp split_timeout(opts) do
    if Keyword.keyword?(opts),
      do: opts |> Keyword.get_values(:timeout) |> timeout_option(Keyword.delete(opts, :timeout)),
      else: {:ok, :config, opts}
  end

  defp timeout_option([], opts), do: {:ok, :config, opts}

  defp timeout_option([timeout], opts) when is_integer(timeout) and timeout > 0,
    do: {:ok, timeout, opts}

  defp timeout_option([_timeout], _opts),
    do: invalid_timeout_option("invalid value for option :timeout")

  defp timeout_option(_timeouts, _opts),
    do: invalid_timeout_option("option :timeout is given more than once")

  defp invalid_timeout_option(message),
    do:
      {:error,
       %Error{reason: :invalid_input, details: {:invalid_option, :timeout}, message: message}}

  defp effective_timeout(:config),
    do: :ex_maps |> Application.get_env(:timeout, @default_timeout) |> configured_timeout()

  defp effective_timeout(timeout), do: {:ok, timeout}

  defp configured_timeout(timeout) when is_integer(timeout) and timeout > 0, do: {:ok, timeout}

  defp configured_timeout(_timeout),
    do:
      {:error,
       %Error{
         reason: :invalid_config,
         details: {:invalid_config, :timeout},
         message: "config :ex_maps, :timeout must be a positive integer"
       }}

  # The item is an atom so a crash report never prints the request; it lives in the closure.
  defp run(%{path: path, body: body, field_mask: field_mask}, timeout, classify) do
    Executor.run(
      [:request],
      fn :request -> classify.(HTTP.post_json(path, body, field_mask)) end,
      max_concurrency: 1,
      timeout: timeout
    )
    |> call_result(timeout)
  end

  defp call_result([{:error, :timeout}], timeout),
    do: {:error, %Error{reason: :timeout, message: "no response within #{timeout} ms"}}

  defp call_result([{:error, :worker_crashed}], _timeout),
    do: {:error, %Error{reason: :worker_crashed, message: "the request process crashed"}}

  defp call_result([result], _timeout), do: result
end
