defmodule ExMaps.Error do
  @moduledoc """
  The error returned by every ExMaps function as `{:error, %ExMaps.Error{}}`.

  It is an exception, so it can also be raised, and `Exception.message/1` returns `:message`.

  Routes and Places report errors with an HTTP status and an `error` body. The
  maps.googleapis.com services (the legacy Directions and Distance Matrix functions, Geocoding,
  Elevation and Time Zone) also answer HTTP 200 with an error `"status"` in the body; such a
  response is an error with `http_status: 200` and `google_status` set to that status, unless
  the status means "no data" (`"ZERO_RESULTS"`, and `"DATA_NOT_AVAILABLE"` for Elevation),
  which is `{:ok, map}`.

  ## Fields

    * `:reason` - the error category; `:invalid_input` means the request or the options were
      rejected locally and nothing was sent to Google
    * `:details` - a machine-readable cause, see `t:details/0`
    * `:message` - a human-readable description; it names option keys, enum values and counts,
      never waypoint values such as addresses
    * `:http_status` - the HTTP status of the response that caused the error, otherwise `nil`;
      it is also set for an HTTP 200 response with an unusable body, and is `200` for an error
      `"status"` in a response body
    * `:google_status` - `error.status` from a Routes or Places error body, for example
      `"PERMISSION_DENIED"`, or the `"status"` of a maps.googleapis.com response body, for
      example `"REQUEST_DENIED"`, otherwise `nil`
  """

  @typedoc """
  The error category:

    * `:invalid_input` - the request or the options were rejected locally; nothing was sent
    * `:invalid_config` - `config :ex_maps, :api_key`, `:timeout` or `:max_concurrency` is
      invalid; nothing was sent
    * `:missing_api_key` - no API key is configured; nothing was sent
    * `:bad_request` - Google answered HTTP 400, or a body status `"INVALID_REQUEST"`,
      `"MAX_WAYPOINTS_EXCEEDED"`, `"MAX_ROUTE_LENGTH_EXCEEDED"`, `"MAX_ELEMENTS_EXCEEDED"` or
      `"MAX_DIMENSIONS_EXCEEDED"`
    * `:unauthenticated` - Google answered HTTP 401
    * `:permission_denied` - Google answered HTTP 403, for example a missing key or a disabled API,
      or a body status `"REQUEST_DENIED"` or `"OVER_DAILY_LIMIT"`
    * `:not_found` - Google answered HTTP 404, or a body status `"NOT_FOUND"`
    * `:rate_limited` - Google answered HTTP 429, or a body status `"OVER_QUERY_LIMIT"`
    * `:server_error` - Google answered HTTP 500 or above, or a body status `"UNKNOWN_ERROR"`
    * `:unexpected_status` - Google answered any other status that is not 200, including 3xx,
      reported an error without an HTTP code inside a 200 response, or an unknown body status
    * `:invalid_response` - an HTTP 200 response whose body is not JSON or has the wrong shape
    * `:transport` - the connection failed, the Finch pool of the Google host (one pool of
      `:max_connections` per host: maps, routes, places) had no free connection within
      `:connect_timeout`, or Google did not answer within `:recv_timeout`
    * `:timeout` - the call did not finish within the ExMaps `:timeout`
    * `:worker_crashed` - the process running the request crashed
  """
  @type reason ::
          :invalid_input
          | :invalid_config
          | :missing_api_key
          | :bad_request
          | :unauthenticated
          | :permission_denied
          | :not_found
          | :rate_limited
          | :server_error
          | :unexpected_status
          | :invalid_response
          | :transport
          | :timeout
          | :worker_crashed

  @typedoc """
  A machine-readable cause. For `:invalid_input`:

    * `{:invalid_request, :expected_keyword_options}` - the options are not a keyword list
    * `{:invalid_request, :expected_origin_and_destination}` - the route request is not
      `%{origin: waypoint, destination: waypoint}`
    * `{:invalid_request, :expected_origins_and_destinations}` - the matrix request is not
      `%{origins: [waypoint, ...], destinations: [waypoint, ...]}`
    * `{:invalid_request, :invalid_coordinates}` - a latitude outside -90..90 or a longitude
      outside -180..180
    * `{:invalid_request, :expected_address_or_components}` - the geocoding address is not a
      non-empty string, or it is `nil` without the `:components` option
    * `{:invalid_request, :expected_location}` - the location is not a
      `{latitude, longitude}` pair of numbers
    * `{:invalid_request, :expected_place_id}` - the place ID is not a non-empty string of
      letters, digits, `_` and `-`
    * `{:invalid_request, :expected_locations}` - the elevation locations are not a non-empty
      list of `{latitude, longitude}` pairs or `{:polyline, encoded}`
    * `{:invalid_request, :expected_path}` - the elevation path is not a list of at least 2
      `{latitude, longitude}` pairs or `{:polyline, encoded}`
    * `{:invalid_request, :invalid_samples}` - the elevation samples are not an integer within
      1..512
    * `{:invalid_request, :expected_text}` - the Places text query or autocomplete input is not
      a non-empty string
    * `{:invalid_request, :expected_photo_name}` - the photo name is not
      `places/PLACE_ID/photos/PHOTO_REFERENCE`
    * `{:invalid_request, :expected_photo_size}` - neither `:max_width_px` nor `:max_height_px`
      is given
    * `{:invalid_request, :invalid_radius}` - the Nearby Search radius is not a number above 0
      and at most 50000
    * `{:unknown_option, key}` - the function does not support `key`
    * `{:invalid_option, key}` - the value of `key` is invalid or `key` is given more than once
    * `{:incompatible_option, key}` - the value of `key` is valid but not with the other options
    * `{:limit_exceeded, limit}` - the request exceeds one of Google's documented limits

  For the other reasons:

    * `{:invalid_config, key}` - `config :ex_maps, key` is invalid (`:invalid_config`)
    * `{:transport, reason}` - the transport error, for example `:econnrefused`, `:timeout` or
      `:checkout_timeout` (no free connection in the host's pool of `:max_connections`)
      (`:transport`)
    * `:invalid_json` - the HTTP 200 body is not JSON (`:invalid_response`)
    * `:unexpected_body` - the HTTP 200 body is JSON of the wrong shape (`:invalid_response`)
    * a list of maps - `error.details` from a Routes or Places error body as returned, `[]`
      when absent, or the `"geocoded_waypoints"` of a Directions `"NOT_FOUND"` body, `[]` for
      other body statuses; `nil` when the body is not a Google error
  """
  @type details ::
          {:invalid_request,
           :expected_keyword_options
           | :expected_origin_and_destination
           | :expected_origins_and_destinations
           | :invalid_coordinates
           | :expected_address_or_components
           | :expected_location
           | :expected_place_id
           | :expected_locations
           | :expected_path
           | :invalid_samples
           | :expected_text
           | :expected_photo_name
           | :expected_photo_size
           | :invalid_radius}
          | {:unknown_option, atom()}
          | {:invalid_option, atom()}
          | {:incompatible_option, atom()}
          | {:limit_exceeded,
             :intermediates | :elements | :address_or_place_id_waypoints | :locations}
          | {:invalid_config, :api_key | :timeout | :max_concurrency}
          | {:transport, atom()}
          | :invalid_json
          | :unexpected_body
          | [map()]

  @typedoc """
  The error struct; every field defaults to `nil`.
  """
  @type t :: %__MODULE__{
          reason: reason() | nil,
          details: details() | nil,
          message: String.t() | nil,
          http_status: non_neg_integer() | nil,
          google_status: String.t() | nil
        }

  defexception [:reason, :details, :message, :http_status, :google_status]
end
