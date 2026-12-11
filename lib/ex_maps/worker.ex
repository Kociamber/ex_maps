defmodule ExMaps.Worker do
  @moduledoc false
  alias ExMaps.{Api, Request}

  @type result :: Api.result()

  @doc """
  Returns the `service` result for one coordinates item and the given options.

  An invalid item or option returns `{:error, reason}` without sending a request; otherwise
  the request is sent to Google API. Nothing is cached.
  """
  @spec get_results(Request.service(), map(), keyword()) :: result()
  def get_results(service, coordinates, options) do
    with {:ok, request} <- Request.build(service, coordinates, options),
         do: Api.send_and_parse_request(request)
  end
end
