defmodule ExMaps.Legacy.Response do
  @moduledoc false

  alias ExMaps.{Error, HTTP, Request, StatusResponse}

  @doc """
  Classifies the result of a Directions or Distance Matrix call; `"OK"` and `"ZERO_RESULTS"`
  are `{:ok, map}`. See `ExMaps.StatusResponse.classify/2`.
  """
  @spec classify(HTTP.response()) :: {:ok, map()} | {:error, Error.t()}
  defdelegate classify(response), to: StatusResponse

  @doc """
  Converts an `ExMaps.Request` error into an `:invalid_input` error; nothing was sent.
  """
  @spec invalid_input(Request.error()) :: {:error, Error.t()}
  def invalid_input(:unsupported_output_format),
    do: error({:invalid_option, :output_format}, "output_format :xml is not supported")

  def invalid_input(details), do: error(details, message(details))

  defp error(details, message),
    do: {:error, %Error{reason: :invalid_input, details: details, message: message}}

  defp message({:unknown_option, key}), do: "unknown option #{inspect(key)}"
  defp message({:invalid_option, key}), do: "invalid value for option #{inspect(key)}"

  defp message({:invalid_request, :expected_keyword_options}),
    do: "options must be a keyword list"

  defp message({:invalid_request, :expected_origin_and_destination}),
    do: "expected %{origin: waypoint, destination: waypoint}"

  defp message({:invalid_request, :expected_origins_and_destinations}),
    do: "expected %{origins: [waypoint, ...], destinations: [waypoint, ...]}"

  defp message({:invalid_request, :invalid_coordinates}),
    do: "latitude must be within -90..90 and longitude within -180..180"
end
