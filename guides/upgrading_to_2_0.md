# Upgrading to 2.0

ExMaps 2.0.0 follows 1.2.0; there is no 1.3.0. It moves to the Routes API, replaces HTTPoison
with Req, removes the response cache and gives every function one result shape:
`{:ok, map}` or `{:error, %ExMaps.Error{}}`.

The biggest change for existing code is the result of `ExMaps.get_directions/2` and
`ExMaps.get_distance_matrix/2`: both the success and the error clauses of your `case`
expressions change. Clauses that no longer match raise `CaseClauseError` at runtime, not at
compile time, so check every call site.

## New in 2.0

- `ExMaps.Routes`: `compute_routes/2`, `compute_route_matrix/2` and `compute_routes_batch/2`
  (Routes API, which new Google Cloud projects must use)
- `ExMaps.Places`: Places API (New) text search, nearby search, details, autocomplete and photos
- `ExMaps.Geocoding`: forward, reverse and place ID geocoding
- `ExMaps.Elevation`: elevation at points and along a path
- `ExMaps.TimeZone`: the time zone of a location
- `ExMaps.Error`: the one error struct returned by every function

## Requirements

Elixir `~> 1.18` (ExMaps uses the built-in `JSON` module). On Elixir 1.17, stay on 1.2.0.

```elixir
# mix.exs
{:ex_maps, "~> 2.0"}
```

The direct dependencies are now `req` and `castore`; `httpoison`, `nebulex` and `jason` are
gone (Req 0.7 still pulls in `jason`).

## Legacy results

Before (1.2), an element was a bare map, `{:error, reason}` or `{:error, http_error, body}`.
After (2.0), it is `{:ok, map}` or `{:error, %ExMaps.Error{}}`:

```elixir
# 1.2
case ExMaps.get_directions([%{origin: "Warsaw", destination: "Kraków"}]) do
  [%{"status" => "OK", "routes" => [route | _]}] -> {:ok, route}
  [%{"status" => "ZERO_RESULTS"}] -> :no_route
  [%{"status" => status}] -> {:error, status}
  [{:error, :too_many_requests, _body}] -> :retry_later
  [{:error, reason}] -> {:error, reason}
end

# 2.0
case ExMaps.get_directions([%{origin: "Warsaw", destination: "Kraków"}]) do
  [{:ok, %{"status" => "OK", "routes" => [route | _]}}] -> {:ok, route}
  [{:ok, %{"status" => "ZERO_RESULTS"}}] -> :no_route
  [{:error, %ExMaps.Error{reason: reason}}] when reason in [:rate_limited, :server_error, :transport, :timeout] -> :retry_later
  [{:error, %ExMaps.Error{} = error}] -> {:error, error.reason, error.google_status}
end
```

- The decoded Google map of a success is unchanged, now inside `{:ok, map}`.
- `"OK"` and `"ZERO_RESULTS"` are successes. Every other top-level `"status"` is an error with
  `http_status: 200` and `google_status` set to the status, for example `"REQUEST_DENIED"`.
- Distance Matrix element statuses (`NOT_FOUND`, `ZERO_RESULTS`, `MAX_ROUTE_LENGTH_EXCEEDED`)
  stay inside the map.
- The raw response body is never part of a result; Google's `error_message` is in `:message`.

## Error mapping

Every 1.2 error term and its 2.0 `%ExMaps.Error{}`.

### A. Local, configuration and execution errors

No request is sent, except for `:timeout` and `:worker_crashed`. `http_status` and
`google_status` are `nil`.

| 1.2 | 2.0 `reason` / `details` / `message` |
|---|---|
| `{:error, {:invalid_request, :expected_origin_and_destination}}` | `:invalid_input` / same tuple / `"expected %{origin: waypoint, destination: waypoint}"` |
| `{:error, {:invalid_request, :expected_origins_and_destinations}}` | `:invalid_input` / same tuple / `"expected %{origins: [waypoint, ...], destinations: [waypoint, ...]}"` |
| `{:error, {:invalid_request, :invalid_coordinates}}` | `:invalid_input` / same tuple / `"latitude must be within -90..90 and longitude within -180..180"` |
| options that are not a keyword list (new) | `:invalid_input` / `{:invalid_request, :expected_keyword_options}` / `"options must be a keyword list"` |
| `{:error, {:invalid_option, key}}` (an option value) | `:invalid_input` / `{:invalid_option, key}` / `"invalid value for option :key"` |
| `:timeout` or `:max_concurrency` given twice (new) | `:invalid_input` / `{:invalid_option, key}` / `"option :key is given more than once"` |
| an unknown option key (was ignored) | `:invalid_input` / `{:unknown_option, key}` / `"unknown option :key"` |
| `{:error, :unsupported_output_format}` | `:invalid_input` / `{:invalid_option, :output_format}` / `"output_format :xml is not supported"` |
| `{:error, {:invalid_option, :timeout \| :max_concurrency}}` caused by config | `:invalid_config` / `{:invalid_config, key}` / `"config :ex_maps, :key must be a positive integer"` |
| `{:error, :missing_api_key}` | `:missing_api_key` / `nil` / `"config :ex_maps, :api_key is missing or empty"` |
| `{:error, {:invalid_config, :api_key}}` | `:invalid_config` / `{:invalid_config, :api_key}` / `"config :ex_maps, :api_key must be a string or a charlist"` |
| `{:error, :timeout}` (the ExMaps `:timeout`) | `:timeout` / `nil` / `"no response within N ms"` |
| `{:error, :worker_crashed}` | `:worker_crashed` / `nil` / `"the request process crashed"` |
| `{:error, {:invalid_config, :cache}}`, `{:error, {:invalid_option, :ttl}}` | never returned (the cache is gone) |
| `{:error, {:invalid_config, {:cache, :enabled}}}` | never returned (the cache is gone) |
| `{:error, {:invalid_config, {:cache, :ttl}}}` | never returned (the cache is gone) |

### B. HTTP 200 responses

| Body | 2.0 result |
|---|---|
| `"status" => "OK"` | `{:ok, map}` |
| `"status" => "ZERO_RESULTS"` (no route) | `{:ok, map}` |
| `"NOT_FOUND"` (a waypoint could not be geocoded) | `:not_found`; `details` is the body's `"geocoded_waypoints"` list, else `[]` |
| `"INVALID_REQUEST"`, `"MAX_WAYPOINTS_EXCEEDED"`, `"MAX_ROUTE_LENGTH_EXCEEDED"`, `"MAX_ELEMENTS_EXCEEDED"`, `"MAX_DIMENSIONS_EXCEEDED"` | `:bad_request`, `details: []` |
| `"REQUEST_DENIED"`, `"OVER_DAILY_LIMIT"` | `:permission_denied`, `details: []` |
| `"OVER_QUERY_LIMIT"` | `:rate_limited`, `details: []` |
| `"UNKNOWN_ERROR"` | `:server_error`, `details: []` |
| any other status | `:unexpected_status`, `details: []` |
| every row above except `OK` and `ZERO_RESULTS` | `http_status: 200`, `google_status: status`, `message` = Google's `"error_message"` if non-empty, else `"Google returned status STATUS"` |
| a JSON object without a string `"status"` | `:invalid_response` / `:unexpected_body` / `"the response body has no status"`, `http_status: 200` |
| JSON that is not an object | `:invalid_response` / `:unexpected_body` / `"the response body is not a JSON object"`, `http_status: 200` |
| not JSON (was `{:error, %Jason.DecodeError{}}`) | `:invalid_response` / `:invalid_json` / `"the response body is not valid JSON"`, `http_status: 200` |

`OVER_DAILY_LIMIT` is `:permission_denied` because retrying does not help: it covers billing
problems and self-imposed daily caps. `google_status` tells it apart from `REQUEST_DENIED`.

### C. Other HTTP statuses

| 1.2 | 2.0 `reason` | `http_status` |
|---|---|---|
| `{:error, :bad_request, body}` (400) | `:bad_request` | 400 |
| `{:error, :api_key_invalid, body}` (401) | `:unauthenticated` | 401 |
| `{:error, :forbidden, body}` (403) | `:permission_denied` | 403 |
| `{:error, :not_found, body}` (404) | `:not_found` | 404 |
| `{:error, :too_many_requests, body}` (429) | `:rate_limited` | 429 |
| `{:error, :server_error, body}` (500 and above) | `:server_error` | the status |
| `{:error, {:unexpected_status, status}, body}` (including 3xx, not followed) | `:unexpected_status` | the status |

`google_status`, `message` and `details` come from the body, first match wins: a Routes-style
`"error"` object gives its `status`, `message` and `details`; a body with a string `"status"`
gives that status, `"error_message"` (or a fallback) and `details: []`; anything else (HTML,
an empty body) gives `nil`, `nil` and `"Google returned HTTP STATUS"`.

### D. Transport errors

| 1.2 | 2.0 `reason` / `details` |
|---|---|
| `{:error, :econnrefused \| :nxdomain \| :closed}` | `:transport` / `{:transport, reason}`, message `"transport error: :reason"` |
| `{:error, :timeout}` from `:recv_timeout`, `{:error, :connect_timeout}` | `:transport` / `{:transport, :timeout}` |
| `{:error, :checkout_timeout}` | `:transport` / `{:transport, :checkout_timeout}` |
| `{:error, {atom, _}}` (for example TLS alerts) | `:transport` / `{:transport, atom}` |
| any other transport term | `:transport` / `{:transport, :unknown}` |

## Other changes

### Unknown options are errors

```elixir
# 1.2: the unknown key was ignored and a request was sent
ExMaps.get_directions(items, travel_mode: :drive)

# 2.0: travel_mode: would return {:unknown_option, :travel_mode} for every item and send nothing;
# the legacy option is mode:
ExMaps.get_directions(items, mode: :driving)
```

Remove or fix the key. `:protocol` (ignored) and `output_format: :json` are still accepted.

### The cache is removed

```elixir
# 1.2
config :ex_maps, :cache, enabled: true, ttl: 600_000
ExMaps.get_directions(items, ttl: 1_000)
ExMaps.Cache.delete_all()

# 2.0
ExMaps.get_directions(items)
```

Delete the `:cache` and `ExMaps.Cache` config (leftovers are ignored with one warning at
start), the `ttl:` option (now `{:unknown_option, :ttl}`) and the `ExMaps.Cache` calls. Cache
in your application if you need to, within Google's terms (see "Operational notes" in
`ExMaps`).

### Deprecated modules are removed

```elixir
# 1.2
ExMaps.DirectionsCoordinator.spawn_workers(items, options)
ExMaps.Api.send_and_parse_request(%{origin: "Warsaw", destination: "Kraków"}, options)

# 2.0
ExMaps.get_directions(items, options)
ExMaps.get_directions([%{origin: "Warsaw", destination: "Kraków"}], options)
```

`ExMaps.DirectionsCoordinator`, `ExMaps.DistanceMatrixCoordinator`, `ExMaps.MainCoordinator`,
`ExMaps.RequestString`, `ExMaps.Api.send_and_parse_request/2` and `ExMaps.Worker.get_results/2`
are gone. Call `ExMaps.get_directions/2` and `ExMaps.get_distance_matrix/2`.

### Timeouts

```elixir
# 1.2: :timeout was the ExMaps :timeout or :recv_timeout
case ExMaps.get_directions(items) do
  [{:error, reason}] when reason in [:timeout, :connect_timeout] -> :retry
  other -> other
end

# 2.0: :timeout is the ExMaps :timeout; :transport covers :recv_timeout, connect and a busy pool
case ExMaps.get_directions(items) do
  [{:error, %ExMaps.Error{reason: reason}}] when reason in [:timeout, :transport] -> :retry
  other -> other
end
```

Check both reasons in retry code.

### Execution option errors

```elixir
# 1.2: both returned {:error, {:invalid_option, :timeout}}
ExMaps.get_directions(items, timeout: 0)
# with config :ex_maps, timeout: 0

# 2.0
ExMaps.get_directions(items, timeout: 0)
#=> every item {:error, %ExMaps.Error{reason: :invalid_input, details: {:invalid_option, :timeout}}}
# with config :ex_maps, timeout: 0
#=> every item {:error, %ExMaps.Error{reason: :invalid_config, details: {:invalid_config, :timeout}}}
```

Fix the value. A key given twice is now an error too.

### Connection pools

```elixir
# 1.2: one hackney pool of 50 connections shared by all hosts
config :ex_maps, max_connections: 50

# 2.0: one Finch pool per Google host (maps, routes, places), each of up to 50 connections
config :ex_maps, max_connections: 50
```

Lower the value if you relied on the shared total. An invalid value now stops `:ex_maps` from
starting. The connect part of `:connect_timeout` is read when `:ex_maps` starts, so restart
after changing it; the wait for a free pool connection is still read on every call.

### HTTP client and TLS

Requests go through Req, Finch and Mint instead of HTTPoison and hackney. The user agent is
`req/0.7.x`. TLS uses the operating system's CA store, falling back to `CAStore`. If you attach
Finch telemetry handlers, read "Operational notes" in `ExMaps`: the events include the API key.

### Public types

`ExMaps.error/0`, `ExMaps.http_error/0` and `ExMaps.ttl/0` are gone. `ExMaps.result/0` is
`{:ok, map()} | {:error, ExMaps.Error.t()}`; use `ExMaps.Error.t/0` for errors.

### Deprecation in the docs

`ExMaps.get_directions/2` and `ExMaps.get_distance_matrix/2` are marked deprecated in the docs
only; there is no compile warning, and both stay in 2.x. Move to `ExMaps.Routes` at your pace,
see [Migrating to Routes](migrating_to_routes.md).

## Checklist

- [ ] Elixir `~> 1.18`, `{:ex_maps, "~> 2.0"}`
- [ ] Wrap legacy success clauses in `{:ok, _}`
- [ ] Replace `"status"` error checks with `ExMaps.Error` `reason` or `google_status`
- [ ] Replace `{:error, http_error, body}` 3-tuples and bare `{:error, atom}` terms with
      `{:error, %ExMaps.Error{}}`
- [ ] Retry only on `:rate_limited`, `:server_error`, `:transport` and `:timeout`
- [ ] Drop `ttl:`, the `:cache` / `ExMaps.Cache` config and `ExMaps.Cache` calls
- [ ] Replace calls to the removed coordinator and compatibility modules
- [ ] Remove or fix unknown option keys
- [ ] Review `:max_connections` (now per host) and Finch telemetry handlers
