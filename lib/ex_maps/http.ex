defmodule ExMaps.HTTP do
  @moduledoc """
  HTTP boundary for the Google Maps legacy web services.

  `get/2` adds the configured API key to the query, sends the request through the `:ex_maps`
  hackney pool and returns only the status code and body, or the transport error reason.
  It never returns the request URL or HTTPoison structs, so the key cannot leak into
  results, logs or exit reasons.

  Configuration (`config :ex_maps, ...`):

    * `:api_key` - read on every call; `nil` or `""` returns `{:error, :missing_api_key}`
      without sending a request
    * `:recv_timeout` - response timeout in milliseconds, default `10_000`
    * `:connect_timeout` - connection timeout in milliseconds, default `5_000`
    * `:legacy_base_url` - scheme, host and optional port replacing
      `https://maps.googleapis.com` (testing or proxy aid, no trailing slash)
  """

  alias ExMaps.Request

  @default_base_url "https://maps.googleapis.com"
  @default_recv_timeout 10_000
  @default_connect_timeout 5_000

  @type response :: {:ok, non_neg_integer(), binary()} | {:error, :missing_api_key | term()}

  @doc """
  Sends a GET request for `path` with the encoded `params` plus the configured API key.

  Returns `{:ok, status, body}` for any HTTP response and `{:error, reason}` for a missing
  key or a transport error (for example `:econnrefused` or `:timeout`).
  """
  @spec get(String.t(), [Request.param()]) :: response()
  def get(path, params) do
    case Application.get_env(:ex_maps, :api_key) do
      key when key in [nil, ""] -> {:error, :missing_api_key}
      key -> path |> url(params, key) |> request()
    end
  end

  @doc false
  @spec url(String.t(), [Request.param()], term()) :: String.t()
  def url(path, params, key) do
    base_url() <> path <> "?" <> URI.encode_query(params ++ [{"key", key}], :rfc3986)
  end

  defp request(url) do
    url
    |> HTTPoison.get([],
      hackney: [pool: :ex_maps],
      recv_timeout: Application.get_env(:ex_maps, :recv_timeout, @default_recv_timeout),
      timeout: Application.get_env(:ex_maps, :connect_timeout, @default_connect_timeout)
    )
    |> to_response()
  end

  defp to_response({:ok, %HTTPoison.Response{status_code: status, body: body}}),
    do: {:ok, status, body}

  defp to_response({:error, %HTTPoison.Error{reason: reason}}), do: {:error, reason}

  defp base_url do
    Application.get_env(:ex_maps, :legacy_base_url) || @default_base_url
  end
end
