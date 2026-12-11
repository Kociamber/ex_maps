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

  A result is `{:ok, map}` with the decoded Google JSON map when its `"status"` is `"OK"` or
  `"ZERO_RESULTS"`, otherwise `{:error, %ExMaps.Error{}}`, see `t:result/0`. Requests always use
  HTTPS and the API key never appears in results.

  ## Configuration

      # config/runtime.exs
      config :ex_maps, api_key: System.get_env("MAPS_API_KEY")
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
