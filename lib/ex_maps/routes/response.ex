defmodule ExMaps.Routes.Response do
  @moduledoc false

  alias ExMaps.{Error, HTTP}

  @stream_error_message "Google returned an error in the response"

  @doc """
  Classifies the result of a `computeRoutes` call.

  HTTP 200 with a JSON object is `{:ok, map}`; `%{}` means no route was found. Everything else
  is `{:error, %ExMaps.Error{}}`. The response body is never part of a result.
  """
  @spec routes(HTTP.response()) :: {:ok, map()} | {:error, Error.t()}
  def routes({:ok, 200, body}), do: body |> Jason.decode() |> routes_body()
  def routes(response), do: failure(response)

  @doc """
  Classifies the result of a `computeRouteMatrix` call.

  HTTP 200 with a JSON array of objects is `{:ok, elements}`, with missing `"originIndex"` and
  `"destinationIndex"` set to `0` and the elements sorted by them (stable). An element with an
  `"error"` key makes the whole call `{:error, %ExMaps.Error{http_status: 200}}`. Everything
  else is `{:error, %ExMaps.Error{}}`. The response body is never part of a result.
  """
  @spec matrix(HTTP.response()) :: {:ok, [map()]} | {:error, Error.t()}
  def matrix({:ok, 200, body}), do: body |> Jason.decode() |> matrix_body()
  def matrix(response), do: failure(response)

  defp routes_body({:ok, route}) when is_map(route), do: {:ok, route}
  defp routes_body({:ok, _other}), do: unexpected_body("the response body is not a JSON object")
  defp routes_body({:error, _reason}), do: invalid_json()

  defp matrix_body({:ok, elements}) when is_list(elements) do
    if Enum.all?(elements, &is_map/1),
      do: matrix_elements(elements),
      else: not_an_array_of_objects()
  end

  defp matrix_body({:ok, _other}), do: not_an_array_of_objects()
  defp matrix_body({:error, _reason}), do: invalid_json()

  defp matrix_elements(elements) do
    case Enum.find(elements, &Map.has_key?(&1, "error")) do
      nil -> {:ok, sort_elements(elements)}
      element -> google_error(stream_reason(element), 200, {:ok, element}, @stream_error_message)
    end
  end

  defp sort_elements(elements) do
    elements
    |> Enum.map(&(&1 |> Map.put_new("originIndex", 0) |> Map.put_new("destinationIndex", 0)))
    |> Enum.sort_by(&{&1["originIndex"], &1["destinationIndex"]})
  end

  defp stream_reason(%{"error" => %{"code" => code}}), do: status_reason(code)
  defp stream_reason(_element), do: :unexpected_status

  defp failure({:ok, status, body}),
    do:
      google_error(
        status_reason(status),
        status,
        Jason.decode(body),
        "Google returned HTTP #{status}"
      )

  defp failure({:error, :missing_api_key}),
    do:
      {:error,
       %Error{
         reason: :missing_api_key,
         message: "config :ex_maps, :api_key is missing or empty"
       }}

  defp failure({:error, {:invalid_config, :api_key}}),
    do:
      {:error,
       %Error{
         reason: :invalid_config,
         details: {:invalid_config, :api_key},
         message: "config :ex_maps, :api_key must be a string or a charlist"
       }}

  defp failure({:error, reason}) when is_atom(reason), do: transport(reason)
  defp failure({:error, {reason, _rest}}) when is_atom(reason), do: transport(reason)
  defp failure({:error, _reason}), do: transport(:unknown)

  defp transport(reason),
    do:
      {:error,
       %Error{
         reason: :transport,
         details: {:transport, reason},
         message: "transport error: #{inspect(reason)}"
       }}

  defp status_reason(400), do: :bad_request
  defp status_reason(401), do: :unauthenticated
  defp status_reason(403), do: :permission_denied
  defp status_reason(404), do: :not_found
  defp status_reason(429), do: :rate_limited
  defp status_reason(status) when is_integer(status) and status >= 500, do: :server_error
  defp status_reason(_status), do: :unexpected_status

  defp google_error(reason, http_status, decoded, fallback) do
    {:error,
     struct!(
       Error,
       Map.merge(google_fields(decoded, fallback), %{reason: reason, http_status: http_status})
     )}
  end

  defp google_fields({:ok, %{"error" => error}}, fallback) when is_map(error),
    do: error_fields(error, fallback)

  defp google_fields({:ok, [%{"error" => error} | _rest]}, fallback) when is_map(error),
    do: error_fields(error, fallback)

  defp google_fields(_decoded, fallback),
    do: %{google_status: nil, details: nil, message: fallback}

  defp error_fields(error, fallback) do
    %{
      google_status: binary_or_nil(error["status"]),
      message: message_or(error["message"], fallback),
      details: list_or_empty(error["details"])
    }
  end

  defp binary_or_nil(value) when is_binary(value), do: value
  defp binary_or_nil(_value), do: nil

  defp message_or(message, _fallback) when is_binary(message) and message != "", do: message
  defp message_or(_message, fallback), do: fallback

  defp list_or_empty(details) when is_list(details), do: details
  defp list_or_empty(_details), do: []

  defp invalid_json do
    {:error,
     %Error{
       reason: :invalid_response,
       details: :invalid_json,
       http_status: 200,
       message: "the response body is not valid JSON"
     }}
  end

  defp not_an_array_of_objects,
    do: unexpected_body("the response body is not a JSON array of objects")

  defp unexpected_body(message) do
    {:error,
     %Error{
       reason: :invalid_response,
       details: :unexpected_body,
       http_status: 200,
       message: message
     }}
  end
end
