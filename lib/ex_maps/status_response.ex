defmodule ExMaps.StatusResponse do
  @moduledoc false

  alias ExMaps.{Error, HTTP, ResponseErrors}

  @bad_request_statuses [
    "INVALID_REQUEST",
    "MAX_WAYPOINTS_EXCEEDED",
    "MAX_ROUTE_LENGTH_EXCEEDED",
    "MAX_ELEMENTS_EXCEEDED",
    "MAX_DIMENSIONS_EXCEEDED"
  ]

  @doc """
  Classifies the result of a maps.googleapis.com web service call that reports a body
  `"status"`.

  HTTP 200 with a JSON object whose `"status"` is in `ok_statuses` is `{:ok, map}`; any other
  binary status is an error with `http_status: 200` and `google_status` set. A response that is
  not HTTP 200 reads a Routes-style `"error"` body first, then a `"status"` body. Google's
  message comes from `"error_message"`, then `"errorMessage"`. The response body is never part
  of a result.
  """
  @spec classify(HTTP.response(), [String.t()]) :: {:ok, map()} | {:error, Error.t()}
  def classify(response, ok_statuses \\ ["OK", "ZERO_RESULTS"])

  def classify({:ok, 200, body}, ok_statuses),
    do: body |> Jason.decode() |> ok_body(ok_statuses)

  def classify({:ok, http_status, body} = response, _ok_statuses),
    do: body |> Jason.decode() |> error_body(http_status, response)

  def classify(response, _ok_statuses), do: ResponseErrors.failure(response)

  defp ok_body({:ok, %{"status" => status} = decoded}, ok_statuses) when is_binary(status),
    do: body_status(status in ok_statuses, status, decoded)

  defp ok_body({:ok, decoded}, _ok_statuses) when is_map(decoded),
    do: ResponseErrors.unexpected_body("the response body has no status")

  defp ok_body({:ok, _decoded}, _ok_statuses),
    do: ResponseErrors.unexpected_body("the response body is not a JSON object")

  defp ok_body({:error, _reason}, _ok_statuses), do: ResponseErrors.invalid_json()

  defp body_status(true, _status, decoded), do: {:ok, decoded}

  defp body_status(false, status, decoded),
    do:
      status_error(
        body_reason(status),
        200,
        status,
        decoded,
        "Google returned status #{status}",
        details(status, decoded)
      )

  defp error_body({:ok, %{"error" => error}}, _http_status, response) when is_map(error),
    do: ResponseErrors.failure(response)

  defp error_body({:ok, %{"status" => status} = decoded}, http_status, _response)
       when is_binary(status),
       do:
         status_error(
           ResponseErrors.status_reason(http_status),
           http_status,
           status,
           decoded,
           "Google returned HTTP #{http_status}",
           []
         )

  defp error_body(_decoded, _http_status, response), do: ResponseErrors.failure(response)

  defp status_error(reason, http_status, status, decoded, fallback, details),
    do:
      {:error,
       %Error{
         reason: reason,
         http_status: http_status,
         google_status: status,
         message: message(decoded, fallback),
         details: details
       }}

  defp body_reason(status) when status in @bad_request_statuses, do: :bad_request

  defp body_reason(status) when status in ["REQUEST_DENIED", "OVER_DAILY_LIMIT"],
    do: :permission_denied

  defp body_reason("OVER_QUERY_LIMIT"), do: :rate_limited
  defp body_reason("NOT_FOUND"), do: :not_found
  defp body_reason("UNKNOWN_ERROR"), do: :server_error
  defp body_reason(_status), do: :unexpected_status

  defp details("NOT_FOUND", %{"geocoded_waypoints" => waypoints}) when is_list(waypoints),
    do: waypoints

  defp details(_status, _decoded), do: []

  defp message(%{"error_message" => message}, _fallback)
       when is_binary(message) and message != "",
       do: message

  defp message(%{"errorMessage" => message}, _fallback)
       when is_binary(message) and message != "",
       do: message

  defp message(_decoded, fallback), do: fallback
end
