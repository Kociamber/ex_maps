# ExMaps

[![Hex Version](https://img.shields.io/hexpm/v/ex_maps.svg)](https://hex.pm/packages/ex_maps)
[![Hex Docs](https://img.shields.io/badge/docs-hexpm-blue.svg)](https://hexdocs.pm/ex_maps/)
[![License](https://img.shields.io/hexpm/l/ex_maps.svg)](https://github.com/kociamber/ex_maps/blob/master/LICENSE)
[![Total Download](https://img.shields.io/hexpm/dt/ex_maps.svg)](https://hex.pm/packages/ex_maps)
[![Last Updated](https://img.shields.io/github/last-commit/kociamber/ex_maps.svg)](https://github.com/kociamber/ex_maps/commits/master)

Elixir client for Google Maps Platform web services.

## Installation

Requires Elixir `~> 1.18`.

```elixir
def deps do
  [{:ex_maps, "~> 2.0"}]
end
```

## Configuration

```elixir
# config/runtime.exs
config :ex_maps, api_key: System.fetch_env!("GOOGLE_MAPS_API_KEY")
```

Enable the APIs you call in the key's Google Cloud project: Routes API, Places API (New),
Geocoding API, Elevation API, Time Zone API.

Other settings: see `ExMaps`.

## Usage

### Routes

```elixir
ExMaps.Routes.compute_routes(%{origin: "Warszawa", destination: "Kraków"}, travel_mode: :drive)
#=> {:ok, %{"routes" => [%{"duration" => "...", "distanceMeters" => ..., "polyline" => ...}]}}
```

### Places

```elixir
ExMaps.Places.text_search("pierogi Kraków", fields: ["places.id", "places.displayName"])
#=> {:ok, %{"places" => [%{"id" => "ChIJ...", "displayName" => %{"text" => "..."}}, ...]}}
```

### Geocoding

```elixir
ExMaps.Geocoding.geocode("Plac Defilad 1, Warszawa")
#=> {:ok, %{"status" => "OK", "results" => [%{"place_id" => "ChIJ...", "geometry" => ...}]}}
```

### Elevation

```elixir
ExMaps.Elevation.elevation([{52.2297, 21.0122}])
#=> {:ok, %{"status" => "OK", "results" => [%{"elevation" => ..., "location" => ...}]}}
```

### Time Zone

```elixir
ExMaps.TimeZone.time_zone({52.2297, 21.0122})
#=> {:ok, %{"status" => "OK", "timeZoneId" => "Europe/Warsaw", "rawOffset" => 3600, ...}}
```

### Legacy Directions and Distance Matrix

`ExMaps.get_directions/2` and `ExMaps.get_distance_matrix/2` still work for projects that have
those APIs enabled; see [Migrating to Routes](guides/migrating_to_routes.md).

## Results and errors

Every call returns `{:ok, map}` (a list of elements for `compute_route_matrix/2`) or
`{:error, %ExMaps.Error{}}`; list functions return one such result per request.

```elixir
case ExMaps.Routes.compute_routes(%{origin: "Warszawa", destination: "Kraków"}) do
  {:ok, %{"routes" => [route | _]}} -> {:ok, route}
  {:ok, %{}} -> :no_route
  {:error, %ExMaps.Error{reason: reason, google_status: status}} -> {:error, reason, status}
end
```

See `ExMaps.Error` for every `reason` and field.

## Cost

- The field mask (`fields:` in Routes and Places) chooses both the returned fields and the
  billed SKU.
- The defaults are the cheapest tier; `fields: ["*"]` is the most expensive.
- No retries, nothing is stored: every request ExMaps sends is billed once.

## Guides

- [Upgrading to 2.0](guides/upgrading_to_2_0.md)
- [Migrating to Routes](guides/migrating_to_routes.md)
- [Coming from google_maps](guides/coming_from_google_maps.md)

## License

MIT, see [LICENSE.md](https://github.com/Kociamber/ex_maps/blob/master/LICENSE.md).
