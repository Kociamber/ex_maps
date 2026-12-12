# Coming from google_maps

This guide maps the functions of the `google_maps` Hex package (version 0.11.0) to ExMaps 2.0.
ExMaps is an independent library.

## Setup

- The API key is global config only; there is no per-call `key:` option (passing one returns
  `{:unknown_option, :key}` and sends nothing):

  ```elixir
  # config/runtime.exs
  config :ex_maps, api_key: System.fetch_env!("GOOGLE_MAPS_API_KEY")
  ```

- Places functions use Places API (New). Enable "Places API (New)" in your key's project; it is
  a separate API from "Places API" (Legacy), and enabling one does not enable the other.
- HTTPoison `options:` such as `recv_timeout:` map to the `timeout:` option of each call (the
  whole call) and `config :ex_maps, :recv_timeout` (waiting for data from Google). See
  `ExMaps` for every setting.
- `headers: [{"Accept-Language", "pl"}]` maps to `language: "pl"` (Geocoding, Time Zone) or
  `language_code: "pl"` (Routes, Places).

## Results

- A success is still `{:ok, body}` with the decoded JSON.
- `{:error, status, error_message}` becomes
  `{:error, %ExMaps.Error{google_status: status, message: error_message}}`.
- `ZERO_RESULTS` (and `DATA_NOT_AVAILABLE` for Elevation) is `{:ok, map}`, not an error.
- HTTP and transport errors are `ExMaps.Error` `reason` atoms such as `:rate_limited` or
  `:transport`; see `ExMaps.Error`.

```elixir
case ExMaps.Geocoding.geocode("Plac Defilad 1, Warszawa") do
  {:ok, %{"status" => "OK", "results" => [result | _]}} -> {:ok, result}
  {:ok, %{"status" => "ZERO_RESULTS"}} -> :not_found
  {:error, %ExMaps.Error{google_status: status, message: message}} -> {:error, status, message}
end
```

## Functions

ExMaps module names are shortened below: `Routes` is `ExMaps.Routes` and so on.

| google_maps | ExMaps |
|---|---|
| `directions(o, d, opts)` | `Routes.compute_routes(%{origin: o, destination: d}, travel_mode: :drive)`, or the legacy `ExMaps.get_directions([%{origin: o, destination: d}])` (returns a list) |
| `distance(o, d)` | `Routes.compute_route_matrix(%{origins: [o], destinations: [d]})` |
| `elevation(pts)` | `Elevation.elevation(pts)` |
| `elevation(pts, samples: n)` | `Elevation.elevation_along_path(pts, n)` |
| `geocode("addr")` | `Geocoding.geocode("addr")` |
| `geocode({lat, lng})` | `Geocoding.reverse_geocode({lat, lng})` |
| `geocode({:place_id, id})` | `Geocoding.geocode_place(id)` |
| `geocode(components: ...)` | `Geocoding.geocode(nil, components: [country: "PL", postal_code: "00-001"])` |
| `place_autocomplete(i, offset:, location:, radius:, types:, components: "country:pl", language:)` | `Places.autocomplete(i, input_offset: n, location_bias: {:circle, {lat, lng}, r}, included_primary_types: [type], included_region_codes: ["pl"], language_code: lang, session_token: Places.new_session_token())` |
| `place_query(i)` | `Places.autocomplete(i, include_query_predictions: true)` |
| `place_details(id)` | `Places.place_details(id, fields: ["id", "displayName", "formattedAddress"])` |
| `place_nearby(loc, r, type: t, rankby: "distance")` | `Places.nearby_search(loc, r, included_types: [t], rank_preference: :distance)` |
| `place_nearby` with `keyword`, `name`, `opennow`, `minprice`, `maxprice` or paging | `Places.text_search(q, location_bias: {:circle, loc, r}, open_now: true, price_levels: [:inexpensive, :moderate], page_token: token)` |
| `timezone(loc, timestamp: t)` | `TimeZone.time_zone(loc, timestamp: t)` |
| `get/2` | none |

Waypoints and locations are ExMaps terms: an address string, a `{latitude, longitude}` pair of
numbers or, for Routes, `%{place_id: id}` (not a `"place_id:..."` string). Every
function rejects unknown options with `{:unknown_option, key}` and sends nothing.

## Places (New) compared with Places (Legacy)

- A response field mask is required and decides the price. ExMaps sends the cheapest mask by
  default; use `fields:` to choose, and see "Field masks and cost" in `ExMaps.Places`.
- Responses are camelCase: `"id"` instead of `"place_id"`, `"displayName" => %{"text" => _}`
  instead of `"name"`, `"formattedAddress"` instead of `"formatted_address"`.
- Nearby Search has no paging and returns at most 20 places.
- Session tokens bundle the autocomplete calls of one user with the
  `ExMaps.Places.place_details/2` call that ends the session.
- Find Place is replaced by Text Search (`ExMaps.Places.text_search/2`).
- Photos come back as `{:ok, %{"name" => _, "photoUri" => _}}` from
  `ExMaps.Places.photo_media/2`, not as a redirect to the image.

## Not provided

- XML responses
- A raw request function like `get/2`
- A per-call API key
- Places API (Legacy)
