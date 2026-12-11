# Changelog

## 2.0.0 - YYYY-MM-DD

There is no 1.3.0: 2.0.0 follows 1.2.0. It adds the Routes API, moves to Req, removes the
response cache, gives every function one result shape and adds Places (New), Geocoding,
Elevation and Time Zone. See the "Upgrading to 2.0" guide.

### Added

- `ExMaps.Routes.compute_routes/2` and `ExMaps.Routes.compute_route_matrix/2` for the Routes API
  (`computeRoutes`, `computeRouteMatrix`), which new Google Cloud projects must use. One request
  per call, sent as JSON with the API key in the `X-Goog-Api-Key` header and a response field
  mask, in a supervised task bounded by `:timeout`. Results are `{:ok, decoded_json}` (matrix
  elements sorted by origin and destination index, missing indices set to 0, element errors kept)
  or `{:error, %ExMaps.Error{}}`; nothing is cached or retried
- `ExMaps.Routes.compute_routes_batch/2`: many `compute_routes` requests with bounded
  concurrency (`:max_concurrency`, default 10), a per-request `:timeout` and results in input
  order; a failure affects only its own element
- `ExMaps.Error` exception struct (`reason`, `details`, `message`, `http_status`,
  `google_status`) returned by every ExMaps function, in every API module
- `config :ex_maps, :routes_base_url` (testing or proxy aid; default
  `https://routes.googleapis.com`)
- `config :ex_maps, :places_base_url` (testing or proxy aid; default
  `https://places.googleapis.com`)
- `ExMaps.Geocoding.geocode/2`, `reverse_geocode/2`, `geocode_place/2` (Geocoding API);
  `ZERO_RESULTS` is `{:ok, map}`
- `ExMaps.Elevation.elevation/2` and `elevation_along_path/3` (Elevation API, up to 512 points
  per request)
- `ExMaps.TimeZone.time_zone/2` (Time Zone API; `:timestamp` defaults to now)
- `ExMaps.Places` for Places API (New): `text_search/2`, `nearby_search/3`, `place_details/2`,
  `autocomplete/2` (session tokens, `new_session_token/0`), `photo_media/2`; the cheapest field
  mask by default, `fields:` to choose

### Changed

- HTTP client is Req (Finch, Mint) instead of HTTPoison/hackney; ExMaps never retries, follows
  no redirects and decodes response bodies itself, whatever `config :req, :default_options` says
- `config :ex_maps, :max_connections` sizes one Finch pool per Google host (`maps` for legacy,
  Geocoding, Elevation and Time Zone; `routes`; `places`), not one shared pool; an invalid value
  stops `:ex_maps` from starting
- The connect part of `:connect_timeout` is read when `:ex_maps` starts; pool checkout still
  waits `:connect_timeout` per call
- TLS uses the OS CA store, falling back to `CAStore` (new `castore` dependency)
- Legacy functions reject unknown option keys for every item, with no request (they were
  ignored); `:protocol` and `:output_format` are still accepted
- `get_directions/2` and `get_distance_matrix/2` return `{:ok, map}` or
  `{:error, %ExMaps.Error{}}` per item, like `ExMaps.Routes` (were a bare map, `{:error, reason}`
  or `{:error, http_error, body}`); the raw error body is no longer returned
- Google body statuses other than `OK` and `ZERO_RESULTS` (`REQUEST_DENIED`, `OVER_QUERY_LIMIT`,
  `INVALID_REQUEST`, …) are errors with `google_status` set and `http_status` 200; Distance
  Matrix element statuses stay inside the map
- HTTP 401 is reason `:unauthenticated`, 403 `:permission_denied`, 429 `:rate_limited` (were
  `:api_key_invalid`, `:forbidden`, `:too_many_requests`)
- No answer within `:recv_timeout`, a connect timeout and a busy pool are reason `:transport`
  (`{:transport, :timeout | :checkout_timeout}`); only the ExMaps `:timeout` deadline is reason
  `:timeout`
- An invalid config `:timeout` or `:max_concurrency` is `:invalid_config`, an invalid or
  duplicated option `:invalid_input`
- Crash reports of legacy items no longer include the request (items run as indices)
- Requires Elixir `~> 1.18` (built-in `JSON`); stay on 1.2.0 for Elixir 1.17
- The README is rewritten; configuration, legacy details and operational notes (caching terms,
  Finch telemetry, global Req options) are in the `ExMaps` module docs, with new guides:
  "Upgrading to 2.0", "Migrating to Routes" and "Coming from google_maps"

### Deprecated

- `ExMaps.get_directions/2` and `ExMaps.get_distance_matrix/2` are deprecated in the docs (no
  compile warning); Google keeps the legacy APIs for existing projects, and ExMaps keeps them
  in 2.x

### Removed

- The response cache: `ExMaps.Cache`, the `nebulex` dependency, `config :ex_maps, :cache`, the
  per-call `:ttl` option and the cache configuration errors; a leftover `:cache` or
  `ExMaps.Cache` config is ignored with a warning at start
- `ExMaps.DirectionsCoordinator`, `ExMaps.DistanceMatrixCoordinator`, `ExMaps.MainCoordinator`
  and `ExMaps.RequestString` (deprecated in 1.2.0), and the compatibility functions
  `ExMaps.Api.send_and_parse_request/2` and `ExMaps.Worker.get_results/2`; use
  `ExMaps.get_directions/2` and `ExMaps.get_distance_matrix/2`
- The direct `jason` dependency

### Development

- Internal, pure Routes API request builder `ExMaps.Routes.Request`: request body and response
  field mask for `computeRoutes` and `computeRouteMatrix`, with local validation of Google's
  documented option rules and limits
- Internal `ExMaps.ResponseErrors` and `ExMaps.Execution` shared by the Routes and legacy
  functions; pure legacy response classifier
- Shared input validation and single-call execution used by every API module

## 1.2.0 - 2026-12-11

Google lists the Directions and Distance Matrix APIs as Legacy, and since October 2026 they
cannot be enabled for new Google Cloud projects. This release fixes the legacy client for
existing projects; Routes API support is planned for 1.3.0. Several fixes change behavior, see
"Changed (behavior)".

### Fixed

- Requests are validated and URL-encoded (RFC 3986), so spaces, `&`, `+`, `#` and non-ASCII
  characters reach Google unchanged; integer coordinates work
- `alternatives: true`, waypoint optimization (`{:optimize, true}` in `waypoints` or the new
  `optimize_waypoints: true`), `departure_time: :now` and `DateTime` times are now sent
- A missing (`nil`, `""` or `~c""`) API key returns `{:error, :missing_api_key}` and a key that
  is neither a string nor a charlist returns `{:error, {:invalid_config, :api_key}}`, without
  sending a request
- The API key no longer appears in logs, exit reasons or returned terms
- Errors and bodies whose `"status"` is not `"OK"` are never cached, so a transient failure or a
  denied key no longer sticks until restart
- The cache key is the service plus the normalized request parameters: option order,
  `:timeout`, `:max_concurrency`, `:ttl` and unknown keys no longer create separate entries
- `ExMaps.Cache` defaults to `gc_interval: :timer.hours(1)` and `max_size: 10_000` unless
  `config :ex_maps, ExMaps.Cache` sets them, so it no longer grows without bound; the README's
  former `gc_interval: 3600` meant 3.6 s in Nebulex 2 and has been removed
- Calls no longer queue behind each other: items run in tasks under `ExMaps.TaskSupervisor`,
  started from the calling process, and a caller that exits cancels its pending requests
- Headless releases boot: `:wx`, `:observer` and `:runtime_tools` are no longer started
- The Hex package ships only `lib`, `mix.exs`, `.formatter.exs`, README, LICENSE and CHANGELOG
  (no Dialyzer PLT, about 6 MB less) and has the correct description; the CHANGELOG is back in
  the docs
- Typespecs describe the options by key and the actual results: `ExMaps.option/0`,
  `ExMaps.result/0` and `ExMaps.error/0`; the functions return `[ExMaps.result()]`
- The README documents runtime configuration, the options sent to Google, every error term,
  timeouts, concurrency and limits

### Changed (behavior)

- The response cache is off by default; opt in with
  `config :ex_maps, :cache, enabled: true, ttl: ms` (default ttl 600,000 ms). The per-call `ttl:`
  option (ms) applies only when it is enabled; values other than positive integers (including
  `:infinity`) return `{:error, {:invalid_option, :ttl}}` with no request, and an invalid `:cache`
  config returns `{:error, {:invalid_config, ...}}`
- The function decides the service: `get_directions/2` with `origins`/`destinations` (or
  `get_distance_matrix/2` with `origin`/`destination`, a string or empty lists) returns
  `{:error, {:invalid_request, reason}}` for that item instead of calling the other API
- Invalid values of known options return `{:error, {:invalid_option, key}}` and out-of-range
  coordinates `{:error, {:invalid_request, :invalid_coordinates}}`, with no request; unknown
  option keys are still ignored
- `language: ""` and `region: ""` return `{:error, {:invalid_option, key}}` instead of sending
  an empty parameter
- `output_format: :xml` returns `{:error, :unsupported_output_format}` with no request
- `protocol: :http` is ignored and HTTPS is always used
- HTTP 403, 429 and other unmatched statuses (including 3xx) no longer crash the caller; they
  return `{:error, :forbidden, body}`, `{:error, :too_many_requests, body}` and
  `{:error, {:unexpected_status, status}, body}`
- An item slower than `:timeout` (default 15,000 ms) returns `{:error, :timeout}` instead of
  exiting the caller after 5 s, and an item that crashes returns `{:error, :worker_crashed}`
  instead of failing the whole call
- At most `:max_concurrency` items of one call (default 10) are requested at a time, previously
  all at once, bounded only by the connection pool; both are options and `config :ex_maps` keys,
  and values other than positive integers return `{:error, {:invalid_option, key}}` for every
  item with no request
- Requests use a dedicated, supervised hackney pool `:ex_maps`
  (`config :ex_maps, :max_connections`, default 50, idle connections closed after 15 s), a 10 s
  response timeout (`:recv_timeout`) and a 5 s connect timeout (`:connect_timeout`); when every
  pool connection stays busy for `:connect_timeout`, the item returns
  `{:error, :checkout_timeout}`
- Floats are sent in fixed-point notation with at most 7 decimals
- `ExMaps.Api.send_and_parse_request/2` returns `{:error, reason}` for invalid input instead of
  raising; `ExMaps.RequestString.build/2` returns the encoded URL and raises `ArgumentError` on
  invalid input
- Hosts that use `:wx`, `:observer` or `:runtime_tools` must add them to their own
  `extra_applications`
- Requires Elixir `~> 1.17`; stay on 1.1.3 for Elixir 1.12-1.16
- The application no longer logs a message when it starts

### Deprecated

- `ExMaps.DirectionsCoordinator`, `ExMaps.DistanceMatrixCoordinator` and
  `ExMaps.MainCoordinator`: no coordinator processes are started, `start_link/1` returns
  `:ignore` and `spawn_workers/2` behaves like `ExMaps.get_directions/2` /
  `ExMaps.get_distance_matrix/2`
- `ExMaps.RequestString.build/2`; use `ExMaps.get_directions/2` or `ExMaps.get_distance_matrix/2`
- `ExMaps.Api`, `ExMaps.Worker`, `ExMaps.RequestString`, the coordinators and
  `ExMaps.Application` are internal and no longer documented; they still exist in 1.x

### Removed

- The unused `shards` dependency (and the `n_shards` cache option from `config/config.exs`)
- The Dialyzer PLT from the repository and the package; it is now built in `_build/plts`

### Development

- Offline test harness: Bypass-based `ExMaps.FakeGoogle` helpers; tests that call Google are
  tagged `:live`, live in `test/live/` and are excluded by default
- The `:legacy_base_url` config key (testing or proxy aid); when unset the Google host is used
- GitHub Actions (Elixir 1.17 / OTP 27 and Elixir 1.20 / OTP 29) replace Travis CI, with package
  contents and headless release boot checks
- Updated credo, dialyxir and ex_doc; removed unused entries from `mix.lock`

## 1.1.3 - 2024-07-11

### Changed

- Updated dependencies: Nebulex 1.x → 2.6 (cache TTL and GC intervals are now in milliseconds)
  and HTTPoison 1.4 → 2.0
- HTTP 400 returns `:bad_request` (was `:not_found`); 401 and 5xx responses are now handled
- Malformed JSON returns an error tuple instead of raising

### Known issues (fixed in 1.2.0)

- `:wx`, `:observer` and `:runtime_tools` were added to `extra_applications`, so headless
  releases of host applications could fail to boot
- The package included a 6 MB Dialyzer PLT and described itself as an OpenWeatherMap client

## 1.1.2 - 2019-02-19

- Version bump only; no code changes since 1.1.1

## 1.1.1 - 2019-02-12

### Changed

- Requires Elixir `~> 1.8` (was `~> 1.7`); dependency updates

## 1.1.0 - 2018-11-14

### Added

- Distance Matrix interface and the tests

### Modified

- Architectural overhaul: each interface type (calculate directions, distance matrix) now has
  its own supervised GenServer process. This process is responsible for spawning child worker
  tasks for API calls / caching purposes. It allows to reduce queuing for multi interfaces calls.
- Re-factored and prettified code ;)

## 1.0.0 - 2018-08-30

### Added

- Basic ExDoc configuration
- Markdown documentation (README, LICENSE, CHANGELOG)
