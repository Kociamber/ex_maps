defmodule ExMaps.Worker do
  @moduledoc false
  alias ExMaps.{Api, Cache, Request}

  @default_ttl :timer.minutes(10)

  @type result :: Api.result()

  @doc """
  Returns the `service` result for one coordinates item and the given options.

  Invalid cache settings or an invalid item return `{:error, reason}` without sending a
  request or touching the cache. Otherwise the cached result is returned when the cache is
  enabled and holds one, or the request is sent to Google API.

  The cache (`config :ex_maps, :cache, enabled: boolean, ttl: ms`, default off and
  `600_000`) is keyed by `{service, params}`, so option order, execution options and unknown
  keys never create separate entries. Only maps whose `"status"` is `"OK"` are stored. An
  invalid per-call `ttl:` returns `{:error, {:invalid_option, :ttl}}` even when the cache is
  off; an invalid config returns `{:error, {:invalid_config, :cache | {:cache, key}}}`.
  """
  @spec get_results(Request.service(), map(), keyword()) :: result()
  def get_results(service, coordinates, options) do
    with {:ok, ttl} <- cache_ttl(options),
         {:ok, request} <- Request.build(service, coordinates, options) do
      fetch(request, {service, request.params}, ttl)
    end
  end

  @doc """
  Same as `get_results/3`, with the service inferred from the coordinate keys.
  """
  @spec get_results(map(), keyword()) :: result()
  def get_results(coordinates, options) do
    get_results(Request.infer_service(coordinates), coordinates, options)
  end

  defp fetch(request, _cache_key, :disabled), do: Api.send_and_parse_request(request)

  defp fetch(request, cache_key, ttl) do
    with nil <- Cache.get(cache_key) do
      request
      |> Api.send_and_parse_request()
      |> store(cache_key, ttl)
    end
  end

  defp store(%{"status" => "OK"} = result, cache_key, ttl) do
    Cache.put(cache_key, result, ttl: ttl)
    result
  end

  defp store(result, _cache_key, _ttl), do: result

  defp cache_ttl(options) do
    with {:ok, call_ttl} <- call_ttl(Keyword.get(options, :ttl)),
         {:ok, config} <- cache_config(Application.get_env(:ex_maps, :cache, [])),
         {:ok, enabled?} <- config_enabled(Keyword.get(config, :enabled, false)),
         {:ok, config_ttl} <- config_ttl(Keyword.get(config, :ttl, @default_ttl)) do
      {:ok, effective_ttl(enabled?, call_ttl, config_ttl)}
    end
  end

  defp effective_ttl(false, _call_ttl, _config_ttl), do: :disabled
  defp effective_ttl(true, call_ttl, config_ttl), do: call_ttl || config_ttl

  defp call_ttl(ttl) when is_nil(ttl) or (is_integer(ttl) and ttl > 0), do: {:ok, ttl}
  defp call_ttl(_ttl), do: {:error, {:invalid_option, :ttl}}

  defp cache_config(config) do
    if Keyword.keyword?(config), do: {:ok, config}, else: {:error, {:invalid_config, :cache}}
  end

  defp config_enabled(enabled) when is_boolean(enabled), do: {:ok, enabled}
  defp config_enabled(_enabled), do: {:error, {:invalid_config, {:cache, :enabled}}}

  defp config_ttl(ttl) when is_integer(ttl) and ttl > 0, do: {:ok, ttl}
  defp config_ttl(_ttl), do: {:error, {:invalid_config, {:cache, :ttl}}}
end
