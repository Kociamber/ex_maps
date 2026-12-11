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
  key or a transport error (for example `:econnrefused`, `:timeout` or `:checkout_timeout`
  when the pool has no free connection within `:connect_timeout`). Never returns the URL or
  Req structs, so the key cannot leak into results, logs or exit reasons.

  Requests go through the `ExMaps.Finch` pool and always set `retry: false`,
  `redirect: false`, `decode_body: false`, `compressed: false` and `http_errors: :return`, so
  `config :req, :default_options` cannot add retries, follow redirects or decode the body.

  The key is a string or a charlist. `nil`, `""` and `~c""` return
  `{:error, :missing_api_key}`; any other term returns `{:error, {:invalid_config, :api_key}}`.
  No request is sent in either case and the value is never part of the error.

  Reads `config :ex_maps` on every call: `:api_key`, `:recv_timeout` (default `10_000`),
  `:connect_timeout` (default `5_000`, the pool checkout wait; the TCP/TLS connect timeout is
  read when `:ex_maps` starts) and `:legacy_base_url` (replaces `https://maps.googleapis.com`;
  testing or proxy aid, no trailing slash).
  """
  @spec get(String.t(), [Request.param()]) :: response()
  def get(path, params) do
    with {:ok, key} <- api_key(Application.get_env(:ex_maps, :api_key)) do
      send_request(:get, url(path, params, key), [], nil)
    end
  end

  @doc """
  Sends a POST request with `body` encoded as JSON to `path` on the Routes API.

  Sends exactly the headers `Content-Type: application/json`, `X-Goog-Api-Key` (the configured
  key) and `X-Goog-FieldMask` (`field_mask`). The key is never part of the URL. Returns
  `{:ok, status, body}` or `{:error, reason}` with the same fixed Req options as `get/2`.

  The key is a string or a charlist. `nil`, `""` and `~c""` return
  `{:error, :missing_api_key}`; any other term returns `{:error, {:invalid_config, :api_key}}`.
  No request is sent in either case.

  Reads `config :ex_maps` on every call: `:api_key`, `:recv_timeout` (default `10_000`),
  `:connect_timeout` (default `5_000`, the pool checkout wait; the TCP/TLS connect timeout is
  read when `:ex_maps` starts) and `:routes_base_url` (replaces
  `https://routes.googleapis.com`; testing or proxy aid, no trailing slash).
  """
  @spec post_json(String.t(), %{String.t() => term()}, String.t()) :: response()
  def post_json(path, body, field_mask) do
    with {:ok, key} <- api_key(Application.get_env(:ex_maps, :api_key)) do
      send_request(
        :post,
        routes_base_url() <> path,
        [
          {"Content-Type", "application/json"},
          {"X-Goog-Api-Key", key},
          {"X-Goog-FieldMask", field_mask}
        ],
        Jason.encode!(body)
      )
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

  defp send_request(method, url, headers, body) do
    Req.request(
      method: method,
      url: url,
      headers: headers,
      body: body,
      finch: [
        name: ExMaps.Finch,
        pool_timeout: Application.get_env(:ex_maps, :connect_timeout, @default_connect_timeout),
        request_timeout: :infinity
      ],
      receive_timeout: Application.get_env(:ex_maps, :recv_timeout, @default_recv_timeout),
      retry: false,
      redirect: false,
      decode_body: false,
      compressed: false,
      http_errors: :return
    )
    |> to_response()
  rescue
    error in RuntimeError -> checkout_timeout(error, __STACKTRACE__)
  end

  defp to_response({:ok, %Req.Response{status: status, body: body}}), do: {:ok, status, body}
  defp to_response({:error, %Req.TransportError{reason: reason}}), do: {:error, reason}
  defp to_response({:error, %Req.HTTPError{reason: reason}}), do: {:error, reason}
  defp to_response({:error, _exception}), do: {:error, :unknown}

  defp checkout_timeout(
         %RuntimeError{message: "Finch was unable to provide a connection" <> _rest},
         _stacktrace
       ),
       do: {:error, :checkout_timeout}

  defp checkout_timeout(error, stacktrace), do: reraise(error, stacktrace)

  defp base_url do
    Application.get_env(:ex_maps, :legacy_base_url) || @default_base_url
  end

  defp routes_base_url do
    Application.get_env(:ex_maps, :routes_base_url) || @routes_base_url
  end
end
