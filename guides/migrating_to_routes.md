# Migrating to Routes

Google lists the Directions and Distance Matrix APIs as
[Legacy](https://developers.google.com/maps/legacy): they cannot be enabled for new Google
Cloud projects since October 2026. Their replacement is the
[Routes API](https://developers.google.com/maps/documentation/routes/migrate-routes), which
`ExMaps.Routes` calls. Enable "Routes API" in your key's project; the API key config stays the
same.

## Functions

| Legacy | Routes |
|---|---|
| `ExMaps.get_directions([request], opts)` | `ExMaps.Routes.compute_routes(request, opts)`, one result |
| `ExMaps.get_directions(requests, opts)` | `ExMaps.Routes.compute_routes_batch(requests, opts)`, a list in input order |
| `ExMaps.get_distance_matrix([request], opts)` | `ExMaps.Routes.compute_route_matrix(request, opts)`, one result |

Requests have the same shape: `%{origin: waypoint, destination: waypoint}` and
`%{origins: [waypoint, ...], destinations: [waypoint, ...]}`, where a waypoint is an address,
a `{latitude, longitude}` pair or `%{place_id: id}`. `ExMaps.Routes` does not interpret the
legacy string prefixes (a string is always sent as an address): replace `"place_id:..."` with
`%{place_id: id}`; `"via:..."` waypoints have no equivalent. There is no matrix batch; call
`compute_route_matrix/2` once per matrix.

```elixir
# Legacy
ExMaps.get_directions([%{origin: "Warszawa", destination: "Kraków"}],
  mode: :driving,
  waypoints: ["Łódź"],
  avoid: [:tolls],
  language: "pl"
)

# Routes
ExMaps.Routes.compute_routes(%{origin: "Warszawa", destination: "Kraków"},
  travel_mode: :drive,
  intermediates: ["Łódź"],
  route_modifiers: [avoid_tolls: true],
  language_code: "pl"
)
```

## Options

| Legacy | Routes |
|---|---|
| `mode: :driving \| :walking \| :bicycling \| :transit` | `travel_mode: :drive \| :walk \| :bicycle \| :transit` (also `:two_wheeler`) |
| `waypoints: [...]` | `intermediates: [...]` (at most 25; not with `:transit`) |
| `optimize_waypoints: true`, or `{:optimize, true}` in `waypoints` | `optimize_waypoint_order: true` |
| `alternatives: true` | `compute_alternative_routes: true` (not with intermediates) |
| `avoid: [:tolls, :highways, :ferries]` | `route_modifiers: [avoid_tolls: true, avoid_highways: true, avoid_ferries: true]`, only with `:drive` or `:two_wheeler` |
| `avoid: [:indoor]` | `route_modifiers: [avoid_indoor: true]`, only with `travel_mode: :walk`, so it cannot be combined with the three above (`{:incompatible_option, :route_modifiers}`) |
| `language: "pl"` | `language_code: "pl"` |
| `region: "pl"` | `region_code: "pl"` |
| `units: :metric \| :imperial` | `units: :metric \| :imperial` |
| `departure_time: t`, `arrival_time: t` (Unix seconds or `DateTime`) | the same; `:arrival_time` only with `:transit` |
| `departure_time: :now` | leave it out (Google uses the current time); for traffic, add `routing_preference: :traffic_aware` |
| `traffic_model: m` | `traffic_model: m`, only with `routing_preference: :traffic_aware_optimal` and `:drive` |
| `transit_mode: :bus` (also `:subway`, `:train`, `:tram`, `:rail`) | `transit_preferences: [allowed_travel_modes: [:bus]]`; `:tram` is `:light_rail` |
| `transit_routing_preference: :less_walking \| :fewer_transfers` | `transit_preferences: [routing_preference: :less_walking \| :fewer_transfers]` |
| `max_concurrency:` | `max_concurrency:` on `compute_routes_batch/2` only |
| `timeout:` | `timeout:` |
| `output_format:`, `protocol:` | none: `{:unknown_option, key}` |

Routes checks more of Google's rules locally, for example which options go with which travel
mode, and returns `:invalid_input` without sending a request. See `ExMaps.Routes.compute_routes/2`
for every option.

## Results

| | Legacy | Routes |
|---|---|---|
| Success | `{:ok, %{"status" => "OK", "routes" => ...}}` | `{:ok, %{"routes" => ...}}`, no `"status"` |
| No route | `{:ok, %{"status" => "ZERO_RESULTS", ...}}` | `{:ok, %{}}` |
| Field names | snake_case, all fields | camelCase, only the fields in the field mask |
| Duration | `"duration" => %{"value" => 160, "text" => "3 mins"}` | `"duration" => "160s"` |
| Distance | `"distance" => %{"value" => 1234, "text" => "1.2 km"}` | `"distanceMeters" => 1234` |
| Matrix | `"rows" => [%{"elements" => [...]}]`, one row per origin | a list of elements, each with `"originIndex"` and `"destinationIndex"`, sorted by them |
| Matrix element status | `"status" => "OK" \| "NOT_FOUND" \| "ZERO_RESULTS" \| ...` | `"condition" => "ROUTE_EXISTS" \| "ROUTE_NOT_FOUND"`; `"status"` absent or `%{}` when OK, `%{"code" => _, "message" => _}` when it failed |

## Field masks and cost

The legacy APIs return every field. Routes returns only the fields in the response field mask,
and the fields and options decide the SKU. The defaults are small:

- `compute_routes/2`: `routes.duration,routes.distanceMeters,routes.polyline.encodedPolyline`
- `compute_route_matrix/2`: `originIndex,destinationIndex,status,condition,distanceMeters,duration`

Ask for more with `fields:`, for example
`fields: ["routes.duration", "routes.distanceMeters", "routes.legs"]`. `fields: ["*"]` returns
everything and is billed at the highest tier. 11 to 25 intermediates,
`optimize_waypoint_order: true` and traffic-aware routing are billed as Pro;
`travel_mode: :two_wheeler` and toll calculation as Enterprise; the matrix is billed per
element (origins x destinations). See
[Routes API usage and billing](https://developers.google.com/maps/documentation/routes/usage-and-billing).

## Errors

Both APIs return `{:error, %ExMaps.Error{}}` with the same set of `reason` atoms, so retry code
carries over. What differs is where Google puts the error:

- Legacy answers HTTP 200 with an error `"status"` in the body: `http_status: 200`,
  `google_status: "REQUEST_DENIED"`, `"OVER_QUERY_LIMIT"` and so on.
- Routes answers with an HTTP error status and an `error` body: for example `http_status: 403`,
  `google_status: "PERMISSION_DENIED"`, or 429 with `"RESOURCE_EXHAUSTED"`.

Code that matches `google_status` strings must be updated. Code that matches `reason` carries
over, except where it detects an invalid API key:

| | Legacy | Routes |
|---|---|---|
| Invalid API key | `:permission_denied` (HTTP 200, `"REQUEST_DENIED"`) | `:bad_request` (HTTP 400, `"reason" => "API_KEY_INVALID"` in `details`) |

```elixir
case ExMaps.Routes.compute_routes(%{origin: "Warszawa", destination: "Kraków"}, travel_mode: :drive) do
  {:ok, %{"routes" => [route | _]}} -> {:ok, route}
  {:ok, %{}} -> :no_route
  {:error, %ExMaps.Error{reason: reason}} when reason in [:rate_limited, :server_error, :transport, :timeout] -> :retry_later
  {:error, %ExMaps.Error{} = error} -> {:error, error.reason, error.google_status}
end
```
