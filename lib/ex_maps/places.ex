defmodule ExMaps.Places do
  @moduledoc """
  A client for the Google Maps [Places API (New)](https://developers.google.com/maps/documentation/places/web-service/op-overview)
  (`places.googleapis.com/v1`): `text_search/2`, `nearby_search/3`, `place_details/2`,
  `autocomplete/2` with `new_session_token/0`, and `photo_media/2`.

  Enable "Places API (New)" for the project of your API key. It is a separate API from the
  legacy "Places API", and enabling one does not enable the other.

  ## Configuration

      config :ex_maps, api_key: System.fetch_env!("GOOGLE_MAPS_API_KEY")

    * `:api_key` - the same key as for the other functions, sent in the `X-Goog-Api-Key`
      header and never in the URL
    * `:places_base_url` - replaces `https://places.googleapis.com`; a testing or proxy aid,
      without a trailing slash
    * `:timeout`, `:recv_timeout`, `:connect_timeout` and `:max_connections` are shared with
      the other functions; Places uses the places.googleapis.com connection pool

  ## Field masks and cost

  The response field mask (`X-Goog-FieldMask`) decides both which fields Google returns and
  which SKU bills the request: the most expensive field in the mask sets the price. Every
  default is the cheapest mask that still answers the call:

  | Function | Default mask | SKU (tier) |
  |---|---|---|
  | `text_search/2` | `places.id,nextPageToken` | Text Search IDs Only (free) |
  | `nearby_search/3` | `places.id,places.displayName,places.formattedAddress,places.location` | Nearby Search Pro (the cheapest tier) |
  | `place_details/2` | `id,formattedAddress,location` | Place Details Essentials |
  | `autocomplete/2` | none | Autocomplete Requests (the mask does not change the price) |
  | `photo_media/2` | none | Place Details Photos (Enterprise) |

  The `fields:` option replaces the default mask with a list of field paths, for example
  `fields: ["places.displayName", "places.rating"]`. `fields: ["*"]` returns every field and
  is billed at the most expensive tier; avoid it outside exploration. Google may move fields
  between tiers; see [Places API usage and billing](https://developers.google.com/maps/documentation/places/web-service/usage-and-billing)
  and [Google Maps Platform pricing](https://developers.google.com/maps/billing-and-pricing/pricing).

  ## Session tokens

  Pass the same `session_token:` (from `new_session_token/0`) to the `autocomplete/2` calls a
  user makes while typing and to the one `place_details/2` call for the place they pick; that
  details call ends the session. Use a new token for the next session: a token that is reused
  after its session ended, or abandoned without a details call, makes each Autocomplete
  request billed per request.

  ## Photos

  `photo_media/2` returns `{:ok, %{"name" => name, "photoUri" => uri}}`: ExMaps asks Google
  for the image URL instead of following its redirect, and never downloads the image. Photo
  names come from the `photos` field of a place. Google's terms require displaying the
  photo's `authorAttributions` with the image.

  ## Execution

  Each call sends at most one request from one supervised process and waits for it at most
  `:timeout` milliseconds (the `timeout:` option, else `config :ex_maps, :timeout`, default
  `15_000`).
  Nothing is cached and nothing is retried.

  ## Results

  A successful call returns the decoded JSON as Google sent it, with string keys and Google's
  camelCase field names. Google omits empty fields, so `{:ok, %{}}` means no results, for
  example a search that matched nothing.

  ## Errors

  A failed call returns `{:error, %ExMaps.Error{}}`. Google's own `error.status`,
  `error.message` and `error.details` are passed through as `:google_status`, `:message` and
  `:details`; Google may quote request values in them. The reasons are those of
  `ExMaps.Routes`, see `t:ExMaps.Error.reason/0`: for example HTTP 400 is `:bad_request`,
  403 (such as Places API (New) not enabled) is `:permission_denied` and a 3xx is
  `:unexpected_status`.

  ## Caching

  Google's terms allow keeping place IDs indefinitely, and latitude and longitude values for
  at most 30 consecutive days. Photo names must not be cached: they expire. See
  [Places API policies](https://developers.google.com/maps/documentation/places/web-service/policies).
  ExMaps caches nothing.
  """

  alias ExMaps.{Error, Execution, HTTP, ResponseErrors}
  alias ExMaps.Places.Request

  @typedoc """
  A `{latitude, longitude}` pair of numbers.
  """
  @type lat_lng :: {number(), number()}

  @typedoc """
  A circle with a radius in metres (0..50000), or a rectangle from its low (south-west) to
  its high (north-east) corner.
  """
  @type area :: {:circle, lat_lng(), number()} | {:rectangle, lat_lng(), lat_lng()}

  @typedoc """
  A price level, sent as `PRICE_LEVEL_INEXPENSIVE` and so on.
  """
  @type price_level :: :inexpensive | :moderate | :expensive | :very_expensive

  @typedoc """
  A `text_search/2` option.
  """
  @type text_search_option ::
          {:included_type, String.t()}
          | {:strict_type_filtering, boolean()}
          | {:include_pure_service_area_businesses, boolean()}
          | {:open_now, boolean()}
          | {:language_code, String.t()}
          | {:region_code, String.t()}
          | {:location_bias, area()}
          | {:location_restriction, {:rectangle, lat_lng(), lat_lng()}}
          | {:min_rating, number()}
          | {:price_levels, [price_level(), ...]}
          | {:rank_preference, :relevance | :distance}
          | {:page_size, 1..20}
          | {:page_token, String.t()}
          | {:fields, [String.t(), ...]}
          | {:timeout, pos_integer()}

  @typedoc """
  A `nearby_search/3` option.
  """
  @type nearby_search_option ::
          {:included_types, [String.t(), ...]}
          | {:excluded_types, [String.t(), ...]}
          | {:included_primary_types, [String.t(), ...]}
          | {:excluded_primary_types, [String.t(), ...]}
          | {:max_result_count, 1..20}
          | {:rank_preference, :popularity | :distance}
          | {:language_code, String.t()}
          | {:region_code, String.t()}
          | {:fields, [String.t(), ...]}
          | {:timeout, pos_integer()}

  @typedoc """
  A `place_details/2` option.
  """
  @type place_details_option ::
          {:language_code, String.t()}
          | {:region_code, String.t()}
          | {:session_token, String.t()}
          | {:fields, [String.t(), ...]}
          | {:timeout, pos_integer()}

  @typedoc """
  An `autocomplete/2` option.
  """
  @type autocomplete_option ::
          {:session_token, String.t()}
          | {:included_primary_types, [String.t(), ...]}
          | {:include_query_predictions, boolean()}
          | {:include_pure_service_area_businesses, boolean()}
          | {:included_region_codes, [String.t(), ...]}
          | {:input_offset, non_neg_integer()}
          | {:language_code, String.t()}
          | {:region_code, String.t()}
          | {:location_bias, area()}
          | {:location_restriction, area()}
          | {:origin, lat_lng()}
          | {:fields, [String.t(), ...]}
          | {:timeout, pos_integer()}

  @typedoc """
  A `photo_media/2` option.
  """
  @type photo_media_option ::
          {:max_width_px, 1..4800} | {:max_height_px, 1..4800} | {:timeout, pos_integer()}

  @doc """
  Searches places by a free-text query, for example `"pizza in Kraków"`
  (`POST /v1/places:searchText`).

  Options (an absent option is not sent and Google applies its default; `nil` is invalid):

    * `:included_type` - a place type, for example `"restaurant"`
    * `:strict_type_filtering` - a boolean; `true` returns only places of `:included_type`
    * `:include_pure_service_area_businesses` - a boolean
    * `:open_now` - a boolean; `true` returns only places open now
    * `:language_code` - the language of the results, for example `"pl"`
    * `:region_code` - a region code that formats and biases the results, for example `"pl"`
    * `:location_bias` - `{:circle, {lat, lng}, radius}` (radius in metres, 0..50000) or
      `{:rectangle, {low_lat, low_lng}, {high_lat, high_lng}}`
    * `:location_restriction` - a rectangle only; cannot be combined with `:location_bias`
      (`{:incompatible_option, :location_restriction}`)
    * `:min_rating` - a number from 0 to 5 in steps of 0.5
    * `:price_levels` - a non-empty list of `t:price_level/0`
    * `:rank_preference` - `:relevance` or `:distance`
    * `:page_size` - an integer within 1..20
    * `:page_token` - the `"nextPageToken"` of the previous page (Google returns at most 60
      results across pages); the other parameters must be the same
    * `:fields` - a non-empty list of field paths replacing the default mask
      `places.id,nextPageToken`; see "Field masks and cost"
    * `:timeout` - a positive integer, the maximum time for the call in milliseconds; defaults
      to `config :ex_maps, :timeout` or `15_000`

  An empty or non-string query is an `:invalid_input` error with
  `{:invalid_request, :expected_text}`, and nothing is sent.

  ## Examples

      iex> ExMaps.Places.text_search("", language_code: "pl")
      {:error, %ExMaps.Error{reason: :invalid_input, details: {:invalid_request, :expected_text}, message: "expected a non-empty string"}}

  A request to Google:

      ExMaps.Places.text_search("pizza in Kraków", fields: ["places.id", "places.displayName"])
      #=> {:ok, %{"places" => [%{"id" => "ChIJ...", "displayName" => %{"text" => "...", ...}}, ...]}}

  """
  @spec text_search(String.t(), [text_search_option()]) :: {:ok, map()} | {:error, Error.t()}
  def text_search(text_query, opts \\ []),
    do: Execution.call(opts, &Request.text_search(text_query, &1), &send_request/1)

  @doc """
  Searches places within `radius` metres (a number above 0, at most 50000) of a
  `{latitude, longitude}` pair (`POST /v1/places:searchNearby`). There is no pagination.

  Options (an absent option is not sent; `nil` is invalid):

    * `:included_types`, `:excluded_types`, `:included_primary_types`,
      `:excluded_primary_types` - non-empty lists of at most 50 place types each
    * `:max_result_count` - an integer within 1..20
    * `:rank_preference` - `:popularity` or `:distance`
    * `:language_code`, `:region_code`, `:timeout` - as for `text_search/2`
    * `:fields` - replaces the default mask
      `places.id,places.displayName,places.formattedAddress,places.location`

  A location that is not a pair of numbers has `{:invalid_request, :expected_location}`, and
  a radius out of range has `{:invalid_request, :invalid_radius}`.

  A request to Google:

      ExMaps.Places.nearby_search({50.0614, 19.9366}, 500, included_types: ["restaurant"])
      #=> {:ok, %{"places" => [%{"id" => "ChIJ...", "displayName" => ..., ...}, ...]}}

  """
  @spec nearby_search(lat_lng(), number(), [nearby_search_option()]) ::
          {:ok, map()} | {:error, Error.t()}
  def nearby_search(location, radius, opts \\ []),
    do: Execution.call(opts, &Request.nearby_search(location, radius, &1), &send_request/1)

  @doc """
  Returns the details of a place (`GET /v1/places/{place_id}`).

  `place_id` is a bare place ID, for example `"ChIJN1t_tDeuEmsRUsoyG83frY4"`, not
  `"places/..."`; anything other than a non-empty string of letters, digits, `_` and `-` has
  `{:invalid_request, :expected_place_id}`.

  Options (an absent option is not sent; `nil` is invalid):

    * `:session_token` - ends an Autocomplete session; see "Session tokens"
    * `:language_code`, `:region_code`, `:timeout` - as for `text_search/2`
    * `:fields` - replaces the default mask `id,formattedAddress,location`

  A request to Google:

      ExMaps.Places.place_details("ChIJN1t_tDeuEmsRUsoyG83frY4", language_code: "en")
      #=> {:ok, %{"id" => "ChIJN1t_tDeuEmsRUsoyG83frY4", "formattedAddress" => "...", "location" => ...}}

  """
  @spec place_details(String.t(), [place_details_option()]) ::
          {:ok, map()} | {:error, Error.t()}
  def place_details(place_id, opts \\ []),
    do: Execution.call(opts, &Request.place_details(place_id, &1), &send_request/1)

  @doc """
  Returns place and query predictions for a partial `input`
  (`POST /v1/places:autocomplete`).

  Options (an absent option is not sent; `nil` is invalid):

    * `:session_token` - groups the calls of one user session; see "Session tokens"
    * `:included_primary_types` - a non-empty list of at most 5 place types
    * `:include_query_predictions` - a boolean
    * `:include_pure_service_area_businesses` - a boolean
    * `:included_region_codes` - a non-empty list of at most 15 region codes
    * `:input_offset` - a non-negative integer, the cursor position in `input`
    * `:location_bias`, `:location_restriction` - a circle or a rectangle as for
      `text_search/2`; not both (`{:incompatible_option, :location_restriction}`)
    * `:origin` - a `{latitude, longitude}` pair; Google then returns distances to it
    * `:language_code`, `:region_code`, `:timeout` - as for `text_search/2`
    * `:fields` - a response field mask; none is sent by default

  An empty or non-string input has `{:invalid_request, :expected_text}`.

  A request to Google:

      token = ExMaps.Places.new_session_token()
      ExMaps.Places.autocomplete("Wawel", session_token: token, language_code: "pl")
      #=> {:ok, %{"suggestions" => [%{"placePrediction" => %{"placeId" => "ChIJ...", ...}}, ...]}}

  """
  @spec autocomplete(String.t(), [autocomplete_option()]) :: {:ok, map()} | {:error, Error.t()}
  def autocomplete(input, opts \\ []),
    do: Execution.call(opts, &Request.autocomplete(input, &1), &send_request/1)

  @doc """
  Returns the image URL of a photo (`GET /v1/{photo_name}/media` with
  `skipHttpRedirect=true`) as `{:ok, %{"name" => name, "photoUri" => uri}}`.

  `photo_name` is the `"name"` of an entry in a place's `photos` field, of the form
  `places/PLACE_ID/photos/PHOTO_REFERENCE`; anything else has
  `{:invalid_request, :expected_photo_name}`. Photo names expire, so fetch them fresh.

  Options (at least one size is required, else `{:invalid_request, :expected_photo_size}`):

    * `:max_width_px`, `:max_height_px` - integers within 1..4800
    * `:timeout` - as for `text_search/2`

  A request to Google:

      ExMaps.Places.photo_media("places/ChIJN1t_tDeuEmsRUsoyG83frY4/photos/AUc7tX...", max_width_px: 400)
      #=> {:ok, %{"name" => "places/.../photos/.../media", "photoUri" => "https://..."}}

  """
  @spec photo_media(String.t(), [photo_media_option()]) :: {:ok, map()} | {:error, Error.t()}
  def photo_media(photo_name, opts),
    do: Execution.call(opts, &Request.photo_media(photo_name, &1), &send_request/1)

  @doc """
  Returns a new random session token (a UUIDv4 string) for `autocomplete/2` and
  `place_details/2`; see "Session tokens".
  """
  @spec new_session_token() :: String.t()
  defdelegate new_session_token, to: Request

  defp send_request(%{method: method, path: path, query: query, body: body, field_mask: mask}),
    do:
      ResponseErrors.json_object(
        HTTP.request(:places, method, path, query: query, body: body, field_mask: mask)
      )
end
