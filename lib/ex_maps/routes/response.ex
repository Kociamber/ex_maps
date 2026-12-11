defmodule ExMaps.Routes.Response do
  @moduledoc false

  alias ExMaps.{Error, HTTP, ResponseErrors}

  @stream_error_message "Google returned an error in the response"

  @doc """
  Classifies the result of a `computeRoutes` call.

  HTTP 200 with a JSON object is `{:ok, map}`; `%{}` means no route was found. Everything else
  is `{:error, %ExMaps.Error{}}`. The response body is never part of a result.
  """
  @spec routes(HTTP.response()) :: {:ok, map()} | {:error, Error.t()}
  def routes({:ok, 200, body}), do: body |> Jason.decode() |> routes_body()
  def routes(response), do: ResponseErrors.failure(response)

  @doc """
  Classifies the result of a `computeRouteMatrix` call.

  HTTP 200 with a JSON array of objects is `{:ok, elements}`, with missing `"originIndex"` and
  `"destinationIndex"` set to `0` and the elements sorted by them (stable). An element with an
  `"error"` key makes the whole call `{:error, %ExMaps.Error{http_status: 200}}`. Everything
  else is `{:error, %ExMaps.Error{}}`. The response body is never part of a result.
  """
  @spec matrix(HTTP.response()) :: {:ok, [map()]} | {:error, Error.t()}
  def matrix({:ok, 200, body}), do: body |> Jason.decode() |> matrix_body()
  def matrix(response), do: ResponseErrors.failure(response)

  defp routes_body({:ok, route}) when is_map(route), do: {:ok, route}

  defp routes_body({:ok, _other}),
    do: ResponseErrors.unexpected_body("the response body is not a JSON object")

  defp routes_body({:error, _reason}), do: ResponseErrors.invalid_json()

  defp matrix_body({:ok, elements}) when is_list(elements) do
    if Enum.all?(elements, &is_map/1),
      do: matrix_elements(elements),
      else: not_an_array_of_objects()
  end

  defp matrix_body({:ok, _other}), do: not_an_array_of_objects()
  defp matrix_body({:error, _reason}), do: ResponseErrors.invalid_json()

  defp matrix_elements(elements) do
    case Enum.find(elements, &Map.has_key?(&1, "error")) do
      nil ->
        {:ok, sort_elements(elements)}

      element ->
        ResponseErrors.google_error(
          stream_reason(element),
          200,
          {:ok, element},
          @stream_error_message
        )
    end
  end

  defp sort_elements(elements) do
    elements
    |> Enum.map(&(&1 |> Map.put_new("originIndex", 0) |> Map.put_new("destinationIndex", 0)))
    |> Enum.sort_by(&{&1["originIndex"], &1["destinationIndex"]})
  end

  defp stream_reason(%{"error" => %{"code" => code}}), do: ResponseErrors.status_reason(code)
  defp stream_reason(_element), do: :unexpected_status

  defp not_an_array_of_objects,
    do: ResponseErrors.unexpected_body("the response body is not a JSON array of objects")
end
