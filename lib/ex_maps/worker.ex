defmodule ExMaps.Worker do
  @moduledoc """
  This module contains definition of Elixir Task which will be used for accessing
  the cache and calling Google API.
  """
  alias ExMaps.{Api, Cache, Request}

  @type result :: map() | {:error, term()} | {:error, atom(), binary()}

  @doc """
  Returns the `service` result for one coordinates item and the given options.

  The request is built with `ExMaps.Request.build/3` first; an invalid item returns its
  `{:error, reason}` without sending a request or touching the cache. Otherwise a cached
  result is returned, or the request is sent to Google API and the result is cached
  with the `:ttl` option.
  """
  @spec get_results(Request.service(), map(), keyword()) :: result()
  def get_results(service, coordinates, options) do
    with {:ok, request} <- Request.build(service, coordinates, options) do
      fetch_cached({coordinates, options}, request, Keyword.get(options, :ttl))
    end
  end

  @doc """
  Same as `get_results/3`, with the service inferred from the coordinate keys.
  """
  @spec get_results(map(), keyword()) :: result()
  def get_results(coordinates, options) do
    get_results(Request.infer_service(coordinates), coordinates, options)
  end

  defp fetch_cached(cache_key, request, ttl) do
    with nil <- Cache.get(cache_key) do
      result = Api.send_and_parse_request(request)
      Cache.put(cache_key, result, ttl: ttl || :infinity)
      result
    end
  end
end
