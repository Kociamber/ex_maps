defmodule ExMaps.HTTP do
  @moduledoc false

  alias ExMaps.Request

  @default_base_url "https://maps.googleapis.com"
  @routes_base_url "https://routes.googleapis.com"
  @default_recv_timeout 10_000
  @default_connect_timeout 5_000

  @type response ::
          {:ok, non_neg_integer(), binary()}
          | {:error, :missing_api_key | {:invalid_config, :api_key} | term()}

  @doc """
  Sends a GET request for `path` with the encoded `params` plus the configured API key.

  Returns `{:ok, status, body}` for any HTTP response and `{:error, reason}` for a missing
  key or a transport error (for example `:econnrefused` or `:timeout`). Never returns the URL
  or HTTPoison structs, so the key cannot leak into results, logs or exit reasons.

  The key is a string or a charlist. `nil`, `""` and `~c""` return
  `{:error, :missing_api_key}`; any other term returns `{:error, {:invalid_config, :api_key}}`.
  No request is sent in either case and the value is never part of the error.

  Reads `config :ex_maps` on every call: `:api_key`, `:recv_timeout` (default `10_000`),
  `:connect_timeout` (default `5_000`) and `:legacy_base_url` (replaces
  `https://maps.googleapis.com`; testing or proxy aid, no trailing slash).
  """
  @spec get(String.t(), [Request.param()]) :: response()
  def get(path, params) do
    with {:ok, key} <- api_key(Application.get_env(:ex_maps, :api_key)) do
      path |> url(params, key) |> request()
    end
  end

  @doc """
  Sends a POST request with `body` encoded as JSON to `path` on the Routes API.

  Sends exactly the headers `Content-Type: application/json`, `X-Goog-Api-Key` (the configured
  key) and `X-Goog-FieldMask` (`field_mask`). The key is never part of the URL, and no
  redirect is followed. Returns `{:ok, status, body}` or `{:error, reason}`, as `get/2`.

  The key is a string or a charlist. `nil`, `""` and `~c""` return
  `{:error, :missing_api_key}`; any other term returns `{:error, {:invalid_config, :api_key}}`.
  No request is sent in either case.

  Reads `config :ex_maps` on every call: `:api_key`, `:recv_timeout` (default `10_000`),
  `:connect_timeout` (default `5_000`) and `:routes_base_url` (replaces
  `https://routes.googleapis.com`; testing or proxy aid, no trailing slash).
  """
  @spec post_json(String.t(), %{String.t() => term()}, String.t()) :: response()
  def post_json(path, body, field_mask) do
    with {:ok, key} <- api_key(Application.get_env(:ex_maps, :api_key)) do
      (routes_base_url() <> path)
      |> HTTPoison.post(
        Jason.encode!(body),
        [
          {"Content-Type", "application/json"},
          {"X-Goog-Api-Key", key},
          {"X-Goog-FieldMask", field_mask}
        ],
        http_options()
      )
      |> to_response()
    end
  end

  @doc false
  @spec url(String.t(), [Request.param()], term()) :: String.t()
  def url(path, params, key) do
    base_url() <> path <> "?" <> URI.encode_query(params ++ [{"key", key}], :rfc3986)
  end

  defp api_key(key) when key in [nil, "", []], do: {:error, :missing_api_key}
  defp api_key(key) when is_binary(key), do: {:ok, key}

  defp api_key(key) when is_list(key) do
    if :io_lib.char_list(key),
      do: {:ok, List.to_string(key)},
      else: {:error, {:invalid_config, :api_key}}
  end

  defp api_key(_key), do: {:error, {:invalid_config, :api_key}}

  defp request(url) do
    url
    |> HTTPoison.get([], http_options())
    |> to_response()
  end

  defp http_options do
    [
      hackney: [pool: :ex_maps],
      recv_timeout: Application.get_env(:ex_maps, :recv_timeout, @default_recv_timeout),
      timeout: Application.get_env(:ex_maps, :connect_timeout, @default_connect_timeout)
    ]
  end

  defp to_response({:ok, %HTTPoison.Response{status_code: status, body: body}}),
    do: {:ok, status, body}

  defp to_response({:error, %HTTPoison.Error{reason: reason}}), do: {:error, reason}

  defp base_url do
    Application.get_env(:ex_maps, :legacy_base_url) || @default_base_url
  end

  defp routes_base_url do
    Application.get_env(:ex_maps, :routes_base_url) || @routes_base_url
  end
end
