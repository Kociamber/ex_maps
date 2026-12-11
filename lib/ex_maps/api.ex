defmodule ExMaps.Api do
  @moduledoc false
  alias ExMaps.{Error, HTTP, Legacy, Request}

  @type result :: {:ok, map()} | {:error, Error.t()}

  @doc """
  Sends a request built by `ExMaps.Request.build/3` and classifies the response with
  `ExMaps.Legacy.Response.classify/1`; see `ExMaps.Error` for the error terms.

  The configured API key is appended to the query parameters by `ExMaps.HTTP`, never earlier.
  """
  @spec send_and_parse_request(Request.t()) :: result()
  def send_and_parse_request(%{path: path, params: params}) do
    path
    |> HTTP.get(params)
    |> Legacy.Response.classify()
  end
end
