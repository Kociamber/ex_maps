defmodule ExMaps.Error do
  @moduledoc """
  The error returned by the Routes API functions as `{:error, %ExMaps.Error{}}`.

  It is an exception, so it can also be raised, and `Exception.message/1` returns `:message`.

  ## Fields

    * `:reason` - the error category; `:invalid_input` means the request or the options were
      rejected locally and nothing was sent to Google
    * `:details` - a machine-readable cause, see `t:details/0`
    * `:message` - a human-readable description; it names option keys, enum values and counts,
      never waypoint values such as addresses
    * `:http_status` - the HTTP status of a failed response, otherwise `nil`
    * `:google_status` - the `"status"` Google returned with a failed response, otherwise `nil`
  """

  @typedoc """
  The error category. `:invalid_input` is returned before any request is sent.
  """
  @type reason :: :invalid_input

  @typedoc """
  The cause of an `:invalid_input` error:

    * `{:invalid_request, :expected_keyword_options}` - the options are not a keyword list
    * `{:invalid_request, :expected_origin_and_destination}` - the route request is not
      `%{origin: waypoint, destination: waypoint}`
    * `{:invalid_request, :expected_origins_and_destinations}` - the matrix request is not
      `%{origins: [waypoint, ...], destinations: [waypoint, ...]}`
    * `{:invalid_request, :invalid_coordinates}` - a latitude outside -90..90 or a longitude
      outside -180..180
    * `{:unknown_option, key}` - the function does not support `key`
    * `{:invalid_option, key}` - the value of `key` is invalid or `key` is given more than once
    * `{:incompatible_option, key}` - the value of `key` is valid but not with the other options
    * `{:limit_exceeded, limit}` - the request exceeds one of Google's documented limits
  """
  @type details ::
          {:invalid_request,
           :expected_keyword_options
           | :expected_origin_and_destination
           | :expected_origins_and_destinations
           | :invalid_coordinates}
          | {:unknown_option, atom()}
          | {:invalid_option, atom()}
          | {:incompatible_option, atom()}
          | {:limit_exceeded, :intermediates | :elements | :address_or_place_id_waypoints}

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
