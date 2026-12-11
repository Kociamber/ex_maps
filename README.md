# ExMaps

[![Hex Version](https://img.shields.io/hexpm/v/ex_maps.svg)](https://hex.pm/packages/ex_maps)
[![Hex Docs](https://img.shields.io/badge/docs-hexpm-blue.svg)](https://hexdocs.pm/ex_maps/)
[![License](https://img.shields.io/hexpm/l/ex_maps.svg)](https://github.com/kociamber/ex_maps/blob/master/LICENSE)
[![Total Download](https://img.shields.io/hexpm/dt/ex_maps.svg)](https://hex.pm/packages/ex_maps)
[![Last Updated](https://img.shields.io/github/last-commit/kociamber/ex_maps.svg)](https://github.com/kociamber/ex_maps/commits/master)

**Google Maps Directions and Distance Matrix (Legacy) API client for Elixir applications.**

> #### Legacy APIs {: .warning}
>
> Google lists the Directions API and the Distance Matrix API as **Legacy**. As of October 2026
> they can no longer be enabled for new Google Cloud projects; existing projects remain fully
> supported. See the [Directions (Legacy) policies](https://developers.google.com/maps/documentation/directions/policies),
> the [Distance Matrix (Legacy) policies](https://developers.google.com/maps/documentation/distance-matrix/policies)
> and the [Legacy overview](https://developers.google.com/maps/legacy).
>
> ExMaps 1.2 works only for projects that already have these APIs enabled. Support for the
> [Routes API](https://developers.google.com/maps/documentation/routes/migrate-routes), which new
> projects must use, is planned for ExMaps 1.3.0.

## Overview

ExMaps calls the [Directions](https://developers.google.com/maps/documentation/directions/get-directions) and [Distance Matrix](https://developers.google.com/maps/documentation/distance-matrix/distance-matrix) web services.

Each item of the list you pass is requested from Google in its own supervised task, started from the calling process. Calls never queue behind each other, results keep the input order, and a crashing or timed-out item returns an error for that item only. If the calling process exits, its pending requests are cancelled. A result is Google's decoded JSON map or an error tuple (see [Errors](#errors)). Requests always use HTTPS.

## Installation

Add ExMaps as a dependency to your `mix.exs` file:

```elixir
defp deps() do
  [{:ex_maps, "~> 1.2"}]
end
```

ExMaps 1.2 requires Elixir `~> 1.17`; stay on 1.1.3 for older versions.

## Configuration

You need an [API key](https://developers.google.com/maps/documentation/directions/get-api-key) of a Google Cloud project with the Directions API and/or Distance Matrix API enabled. Configure it in your application's `config/runtime.exs`, so it is read when the release starts rather than at compile time:

```elixir
import Config

config :ex_maps, api_key: System.get_env("MAPS_API_KEY")
```

The key is read on every call and may be a string or a charlist. When it is `nil`, `""` or `~c""`, every item returns `{:error, :missing_api_key}`; any other non-string, non-charlist value returns `{:error, {:invalid_config, :api_key}}`. In both cases no request is sent. The key never appears in results, logs or exit reasons.

No other configuration is needed; in particular, no Nebulex config. All other keys are optional:

| Key | Default | Meaning |
|---|---|---|
| `:max_concurrency` | `10` | Items of one call requested at the same time |
| `:timeout` | `15_000` | Milliseconds one item may take |
| `:recv_timeout` | `10_000` | Milliseconds to wait for Google's response |
| `:connect_timeout` | `5_000` | Milliseconds to wait for a connection |
| `:max_connections` | `50` | Size of the `:ex_maps` hackney connection pool, read when the application starts |
| `:cache` | `[enabled: false, ttl: 600_000]` | Response cache, see [Caching](#caching) |
| `:legacy_base_url` | `"https://maps.googleapis.com"` | Scheme, host and optional port of the API (testing or proxy aid, no trailing slash) |

`:max_concurrency`, `:timeout` and the cache `:ttl` must be positive integers.

### Caching

Responses are not cached by default. To cache successful responses (`"status" => "OK"`), opt in with a finite time-to-live in milliseconds; a per-call `ttl:` option overrides it:

```elixir
config :ex_maps, :cache, enabled: true, ttl: :timer.minutes(10)
```

Errors and responses with any other `"status"` are never cached. A `departure_time: :now` result is cached for the whole TTL, so its traffic data goes stale; pass a short `ttl:` with such calls. Option order, `:timeout`, `:max_concurrency`, `:ttl` and unknown option keys do not create separate entries. The cache keeps at most 10,000 entries by default; see `ExMaps.Cache` to tune it.

> #### Google caching terms {: .info}
>
> Google's terms restrict caching of Google Maps Platform content. In short, at the time of
> writing: place IDs may be stored indefinitely, while other content such as routes, durations
> and distances should not be pre-fetched, stored or cached except as the terms expressly
> permit. This summary is not legal advice; check the
> [Directions (Legacy) policies](https://developers.google.com/maps/documentation/directions/policies),
> the [Distance Matrix (Legacy) policies](https://developers.google.com/maps/documentation/distance-matrix/policies),
> the [Terms of Service](https://cloud.google.com/maps-platform/terms) and the
> [Service Specific Terms](https://cloud.google.com/maps-platform/terms/maps-service-terms)
> before enabling the cache.

## Usage

The first argument is a list of request items, the second a keyword list of options. A waypoint is an address string, a `{latitude, longitude}` pair of numbers or `%{place_id: id}`, and the types can be mixed.

```elixir
ExMaps.get_directions([
  %{origin: "Warsaw", destination: "Amsterdam"},
  %{origin: {52.3714894, 4.8957388}, destination: %{place_id: "ChIJ..."}}
], units: :metric)
[%{"geocoded_waypoints" => ..., "status" => "OK"}, %{"geocoded_waypoints" => ..., "status" => "OK"}]
```

```elixir
ExMaps.get_distance_matrix([
  %{origins: ["Warsaw", "Kraków"], destinations: ["Amsterdam", "Utrecht"]}
], language: "pl")
[%{"destination_addresses" => ..., "status" => "OK"}]
```

A decoded map is returned whatever its `"status"`, so check it: `"ZERO_RESULTS"`, `"REQUEST_DENIED"` or `"OVER_QUERY_LIMIT"` arrive as maps, not error tuples. Distance Matrix element statuses are passed through unchanged.

### Options

Options sent to Google, for both functions (see the [Directions](https://developers.google.com/maps/documentation/directions/get-directions) and [Distance Matrix](https://developers.google.com/maps/documentation/distance-matrix/distance-matrix) docs for the ones each service uses):

| Option | Values | Sent as |
|---|---|---|
| `:mode` | `:driving`, `:walking`, `:bicycling`, `:transit` | `mode` |
| `:waypoints` | list of waypoints; an element `{:optimize, true}` optimizes their order | `waypoints`, joined with `\|` |
| `:optimize_waypoints` | boolean | `optimize:true` prefix of `waypoints` |
| `:alternatives` | boolean | `alternatives=true`; `false` is not sent |
| `:avoid` | list of `:tolls`, `:highways`, `:ferries`, `:indoor` | `avoid`, joined with `\|`; `[]` is not sent |
| `:language` | non-empty string | `language` |
| `:region` | non-empty string | `region` |
| `:units` | `:metric`, `:imperial` | `units` |
| `:arrival_time` | Unix seconds (non-negative integer) or `DateTime` | `arrival_time` |
| `:departure_time` | Unix seconds, `DateTime` or `:now` | `departure_time` |
| `:traffic_model` | `:best_guess`, `:pessimistic`, `:optimistic` | `traffic_model` |
| `:transit_mode` | `:bus`, `:subway`, `:train`, `:tram`, `:rail` | `transit_mode` |
| `:transit_routing_preference` | `:less_walking`, `:fewer_transfers` | `transit_routing_preference` |

Options handled by ExMaps and never sent:

| Option | Values | Meaning |
|---|---|---|
| `:max_concurrency` | positive integer | Overrides the configured `:max_concurrency` for this call |
| `:timeout` | positive integer | Overrides the configured `:timeout` for this call |
| `:ttl` | positive integer | Cache lifetime in milliseconds; used only when the cache is enabled |
| `:output_format` | `:json` | `:xml` returns `{:error, :unsupported_output_format}` |
| `:protocol` | any | Ignored; HTTPS is always used |

An invalid value of a known option returns `{:error, {:invalid_option, key}}` and no request is sent. Unknown option keys are ignored. Some options are billed at a higher rate (for example `optimize` and more than 10 waypoints, see [Legacy SKUs](https://developers.google.com/maps/billing-and-pricing/sku-details/legacy)).

### Errors

Each failed item returns one of these terms in place of the map:

| Term | When | Request sent |
|---|---|---|
| `{:error, {:invalid_request, :expected_origin_and_destination}}` | a `get_directions/2` item is not `%{origin: waypoint, destination: waypoint}` | no |
| `{:error, {:invalid_request, :expected_origins_and_destinations}}` | a `get_distance_matrix/2` item is not `%{origins: [...], destinations: [...]}` with non-empty lists of waypoints | no |
| `{:error, {:invalid_request, :invalid_coordinates}}` | a latitude outside -90..90 or a longitude outside -180..180 | no |
| `{:error, {:invalid_option, key}}` | an invalid option value (for `:max_concurrency` and `:timeout`, every item) | no |
| `{:error, :unsupported_output_format}` | `output_format: :xml` | no |
| `{:error, {:invalid_config, :cache}}`, `{:error, {:invalid_config, {:cache, key}}}` | invalid `config :ex_maps, :cache` | no |
| `{:error, {:invalid_config, :api_key}}` | the API key is neither a string nor a charlist | no |
| `{:error, :missing_api_key}` | no API key configured | no |
| `{:error, :bad_request, body}` | HTTP 400 | yes |
| `{:error, :api_key_invalid, body}` | HTTP 401 | yes |
| `{:error, :forbidden, body}` | HTTP 403 | yes |
| `{:error, :not_found, body}` | HTTP 404 | yes |
| `{:error, :too_many_requests, body}` | HTTP 429 | yes |
| `{:error, :server_error, body}` | HTTP 500 and above | yes |
| `{:error, {:unexpected_status, status}, body}` | any other non-200 status, including 3xx | yes |
| `{:error, %Jason.DecodeError{}}` | HTTP 200 with a body that is not JSON | yes |
| `{:error, :timeout}` | the item took longer than `:timeout`, or Google did not answer within `:recv_timeout` | yes |
| `{:error, :checkout_timeout}` | every `:max_connections` pool connection stayed busy for `:connect_timeout` | no |
| `{:error, :worker_crashed}` | the item crashed | maybe |
| `{:error, reason}` | any other transport error, for example `:econnrefused` or `:nxdomain` | attempted |

`body` is the raw response body (a binary).

### Limits

ExMaps does not check Google's request limits locally; Google rejects requests that exceed them. For the Legacy APIs these include at most 25 waypoints per Directions request, at most 25 origins or 25 destinations and 100 elements per Distance Matrix request, and URLs of at most 16,384 characters. See [Directions](https://developers.google.com/maps/documentation/directions/get-directions) and [Distance Matrix usage and billing](https://developers.google.com/maps/documentation/distance-matrix/usage-and-billing).

Large lists are requested `:max_concurrency` items at a time (default `10`); keep it at or below `:max_connections` (default `50`). `:max_concurrency` limits one call, while the pool is shared by all calls in the application, so concurrent calls together can exhaust it and get `{:error, :checkout_timeout}`.

## License

This project is MIT licensed. See the [`LICENSE.md`](https://github.com/Kociamber/ex_maps/blob/master/LICENSE.md) file for more details.
