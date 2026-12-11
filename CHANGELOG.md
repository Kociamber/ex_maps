# Changelog

## Unreleased
    - Added simple tests
    - Added an offline test harness: Bypass-based `ExMaps.FakeGoogle` helpers and a smoke test.
      Tests that call Google are tagged `:live`, live in `test/live/` and are excluded by default
    - Added the `:legacy_base_url` config key (testing/proxy aid); when unset the Google host is used as before
    - Replaced Travis CI with GitHub Actions (Elixir 1.17 / OTP 27 and Elixir 1.20 / OTP 29)
    - Stopped tracking the Dialyzer PLT (`priv/plts`); it is now built in `_build/plts`
    - Updated credo, dialyxir and ex_doc; removed unused entries from `mix.lock`
    - Stopped starting `:wx`, `:observer` and `:runtime_tools`; headless releases now boot.
      Hosts that use them must add them to their own `extra_applications`
    - Removed the unused `shards` dependency (and the `n_shards` cache option from `config/config.exs`)
    - Requires Elixir `~> 1.17`; stay on 1.1.3 for Elixir 1.12-1.16
    - The Hex package ships only `lib`, `mix.exs`, `.formatter.exs`, README, LICENSE and CHANGELOG
      (no Dialyzer PLT) and has the correct description; the CHANGELOG is back in the docs
    - Added `ExMaps.Request.build/3`: requests are validated and URL-encoded (RFC 3986), so spaces,
      `&`, `+`, `#` and non-ASCII characters reach Google unchanged; integer coordinates work
    - `alternatives: true`, waypoint optimization (`{:optimize, true}` in `waypoints` or
      `optimize_waypoints: true`), `departure_time: :now` and `DateTime` times are now sent
    - Changed: the function decides the service; `get_directions/2` with `origins`/`destinations`
      (or `get_distance_matrix/2` with `origin`/`destination`, string or empty lists) returns
      `{:error, {:invalid_request, reason}}` for that item instead of calling the other API
    - Changed: invalid values of known options return `{:error, {:invalid_option, key}}` and
      out-of-range coordinates `{:error, {:invalid_request, :invalid_coordinates}}`, with no request;
      unknown option keys are still ignored
    - Changed: `output_format: :xml` returns `{:error, :unsupported_output_format}` with no request;
      `protocol: :http` is ignored and HTTPS is always used
    - Changed: floats are sent in fixed-point notation with at most 7 decimals
    - Deprecated `ExMaps.RequestString.build/2`; it now returns the encoded URL and raises
      `ArgumentError` on invalid input
    - Added `ExMaps.HTTP`: requests use a dedicated, supervised hackney pool `:ex_maps`
      (`config :ex_maps, :max_connections`, default 50), a 10 s response timeout
      (`:recv_timeout`) and a 5 s connect timeout (`:connect_timeout`)
    - A missing (`nil` or `""`) API key returns `{:error, :missing_api_key}` without sending a request
    - The API key no longer appears in logs, exit reasons or returned terms
    - Changed: HTTP 403, 429 and other unmatched statuses (including 3xx) no longer crash the caller;
      they return `{:error, :forbidden, body}`, `{:error, :too_many_requests, body}` and
      `{:error, {:unexpected_status, status}, body}`
    - Changed: `ExMaps.Api.send_and_parse_request/2` returns `{:error, reason}` for input rejected by
      `ExMaps.Request.build/3` instead of raising
    - Added `ExMaps.Executor`: items run in tasks under `ExMaps.TaskSupervisor`, started from the
      calling process, so calls no longer queue behind each other and a caller that exits cancels
      its pending requests
    - Added the `:max_concurrency` (per call, default 10) and `:timeout` (per item, default 15,000 ms)
      options and `config :ex_maps` keys; values other than positive integers return
      `{:error, {:invalid_option, key}}` for every item with no request
    - Changed: an item slower than `:timeout` returns `{:error, :timeout}` instead of exiting the
      caller after 5 s, and an item that crashes returns `{:error, :worker_crashed}` instead of
      failing the whole call
    - Changed: at most 10 items of one call are requested at a time by default (previously all at once,
      bounded only by the connection pool)
    - Deprecated `ExMaps.DirectionsCoordinator`, `ExMaps.DistanceMatrixCoordinator` and
      `ExMaps.MainCoordinator`: no coordinator processes are started, `start_link/1` returns
      `:ignore` and `spawn_workers/2` behaves like `ExMaps.get_directions/2` /
      `ExMaps.get_distance_matrix/2`
    - Changed: the response cache is off by default; opt in with
      `config :ex_maps, :cache, enabled: true, ttl: ms` (default ttl 600,000 ms). The per-call
      `ttl:` option (ms) applies only when it is enabled; values other than positive integers
      (including `:infinity`) return `{:error, {:invalid_option, :ttl}}` with no request, and an
      invalid `:cache` config returns `{:error, {:invalid_config, ...}}`
    - Errors and bodies whose `"status"` is not `"OK"` are never cached, so a transient failure or a
      denied key no longer sticks until restart
    - The cache key is the service plus the normalized request parameters: option order,
      `:timeout`, `:max_concurrency`, `:ttl` and unknown keys no longer create separate entries
    - `ExMaps.Cache` defaults to `gc_interval: :timer.hours(1)` and `max_size: 10_000` unless
      `config :ex_maps, ExMaps.Cache` sets them; the README's former `gc_interval: 3600` meant 3.6 s
      in Nebulex 2 and has been removed

### 1.0.0 - 30-08-2018
### Added
    - Basic ExDoc configuration
    - Markdown documentation (README, LICENSE, CHANGELOG)

### 1.1.0 - 08-08-2018
### Added
    - Distance Matrix interface and the tests
### Modified
    - Architectural overhaul:
      Each interface type (calculate directions, distance matrix) has now own
      supervised GenServer process. This process is responsible for spawning child
      worker tasks for API calls / caching purposes. It allows to reduce queuing
      for multi interfaces calls.
    - Re-factored and prettified code ;)
