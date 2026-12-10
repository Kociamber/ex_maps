defmodule ExMaps.Api do
  @moduledoc """
  Sends Google Maps legacy requests and classifies the responses.

  | Outcome | Result |
  |---|---|
  | 200 with JSON | the decoded map, whatever its `"status"` |
  | 200 with invalid JSON | `{:error, %Jason.DecodeError{}}` |
  | 400 | `{:error, :bad_request, body}` |
  | 401 | `{:error, :api_key_invalid, body}` |
  | 403 | `{:error, :forbidden, body}` |
  | 404 | `{:error, :not_found, body}` |
  | 429 | `{:error, :too_many_requests, body}` |
  | 500 and above | `{:error, :server_error, body}` |
  | any other status | `{:error, {:unexpected_status, status}, body}` |
  | missing API key | `{:error, :missing_api_key}`, no request sent |
  | transport error | `{:error, reason}` |
  """
  alias ExMaps.{HTTP, Request}

  @type result ::
          map()
          | {:error, term()}
          | {:error,
             :bad_request
             | :api_key_invalid
             | :forbidden
             | :not_found
             | :too_many_requests
             | :server_error
             | {:unexpected_status, non_neg_integer()}, binary()}

  @doc """
  Sends a request built by `ExMaps.Request.build/3` and classifies the response.

  The configured API key is appended to the query parameters by `ExMaps.HTTP`, never earlier.
  """
  @spec send_and_parse_request(Request.t()) :: result()
  def send_and_parse_request(%{path: path, params: params}) do
    path
    |> HTTP.get(params)
    |> parse_response()
  end

  @doc """
  Sends a request for the given coordinates and options and classifies the response.

  Kept for compatibility. The service is inferred from the coordinate keys; input rejected
  by `ExMaps.Request.build/3` returns its `{:error, reason}` without sending a request.

  ## Examples

      iex> ExMaps.Api.send_and_parse_request(%{origin: "Warsaw", destination: "Amsterdam"}, [])
      %{"status" => "OK", ...}

  """
  @spec send_and_parse_request(map(), keyword()) :: result()
  def send_and_parse_request(coordinates, options) do
    with {:ok, request} <-
           Request.build(Request.infer_service(coordinates), coordinates, options) do
      send_and_parse_request(request)
    end
  end

  defp parse_response({:ok, 200, body}) do
    with {:ok, response} <- Jason.decode(body), do: response
  end

  defp parse_response({:ok, 400, body}), do: {:error, :bad_request, body}
  defp parse_response({:ok, 401, body}), do: {:error, :api_key_invalid, body}
  defp parse_response({:ok, 403, body}), do: {:error, :forbidden, body}
  defp parse_response({:ok, 404, body}), do: {:error, :not_found, body}
  defp parse_response({:ok, 429, body}), do: {:error, :too_many_requests, body}
  defp parse_response({:ok, status, body}) when status >= 500, do: {:error, :server_error, body}
  defp parse_response({:ok, status, body}), do: {:error, {:unexpected_status, status}, body}
  defp parse_response({:error, reason}), do: {:error, reason}
end
