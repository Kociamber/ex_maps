defmodule ExMaps.ResponseErrors do
  @moduledoc false

  alias ExMaps.{Error, HTTP}

  @doc """
  Converts a response that is not HTTP 200, or an `ExMaps.HTTP` error, into an error.

  Google's `error.status`, `error.message` and `error.details` are read from a Routes-style body
  (`%{"error" => error}` or `[%{"error" => error} | _]`); any other body gives the message
  `"Google returned HTTP <status>"`. The body itself is never part of the error.
  """
  @spec failure(HTTP.response()) :: {:error, Error.t()}
  def failure({:ok, status, body}),
    do:
      google_error(
        status_reason(status),
        status,
        Jason.decode(body),
        "Google returned HTTP #{status}"
      )

  def failure({:error, :missing_api_key}),
    do:
      {:error,
       %Error{
         reason: :missing_api_key,
         message: "config :ex_maps, :api_key is missing or empty"
       }}

  def failure({:error, {:invalid_config, :api_key}}),
    do:
      {:error,
       %Error{
         reason: :invalid_config,
         details: {:invalid_config, :api_key},
         message: "config :ex_maps, :api_key must be a string or a charlist"
       }}

  def failure({:error, reason}) when is_atom(reason), do: transport(reason)
  def failure({:error, {reason, _rest}}) when is_atom(reason), do: transport(reason)
  def failure({:error, _reason}), do: transport(:unknown)

  @doc """
  Maps an HTTP status other than 200 to an `t:ExMaps.Error.reason/0`.
  """
  @spec status_reason(term()) :: Error.reason()
  def status_reason(400), do: :bad_request
  def status_reason(401), do: :unauthenticated
  def status_reason(403), do: :permission_denied
  def status_reason(404), do: :not_found
  def status_reason(429), do: :rate_limited
  def status_reason(status) when is_integer(status) and status >= 500, do: :server_error
  def status_reason(_status), do: :unexpected_status

  @doc """
  Builds an error with `reason` and `http_status`, reading Google's fields from the `decoded`
  Routes-style body, or using `fallback` as the message when the body is not a Google error.
  """
  @spec google_error(
          Error.reason(),
          non_neg_integer(),
          {:ok, term()} | {:error, term()},
          String.t()
        ) ::
          {:error, Error.t()}
  def google_error(reason, http_status, decoded, fallback) do
    {:error,
     struct!(
       Error,
       Map.merge(google_fields(decoded, fallback), %{reason: reason, http_status: http_status})
     )}
  end

  @doc """
  The error for an HTTP 200 body that is not JSON.
  """
  @spec invalid_json() :: {:error, Error.t()}
  def invalid_json do
    {:error,
     %Error{
       reason: :invalid_response,
       details: :invalid_json,
       http_status: 200,
       message: "the response body is not valid JSON"
     }}
  end

  @doc """
  The error for an HTTP 200 body that is JSON of the wrong shape, described by `message`.
  """
  @spec unexpected_body(String.t()) :: {:error, Error.t()}
  def unexpected_body(message) do
    {:error,
     %Error{
       reason: :invalid_response,
       details: :unexpected_body,
       http_status: 200,
       message: message
     }}
  end

  defp transport(reason),
    do:
      {:error,
       %Error{
         reason: :transport,
         details: {:transport, reason},
         message: "transport error: #{inspect(reason)}"
       }}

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
end
