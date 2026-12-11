defmodule ExMaps.Worker do
  @moduledoc false
  alias ExMaps.{Api, Legacy, Request}

  @type result :: Api.result()

  @doc """
  Returns the `service` result for one coordinates item and the given options.

  An invalid item or option returns an `:invalid_input` error without sending a request;
  otherwise the request is sent to Google API. Nothing is cached.
  """
  @spec get_results(Request.service(), term(), list()) :: result()
  def get_results(service, coordinates, options) do
    case Request.build(service, coordinates, options) do
      {:ok, request} -> Api.send_and_parse_request(request)
      {:error, reason} -> Legacy.Response.invalid_input(reason)
    end
  end
end
