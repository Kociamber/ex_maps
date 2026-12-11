defmodule ExMaps.Geocoding.Request do
  @moduledoc false

  alias ExMaps.{Error, Input}

  @type t :: %{path: String.t(), params: [{String.t(), String.t()}]}

  @path "/maps/api/geocode/json"

  @geocode_keys [:components, :bounds, :language, :region]
  @reverse_keys [:result_type, :location_type, :language, :region]

  @component_keys [:postal_code, :country, :route, :locality, :administrative_area]
  @single_component_keys [:postal_code, :country, :route]
  @location_types [:rooftop, :range_interpolated, :geometric_center, :approximate]

  @place_id ~r/\A[A-Za-z0-9_-]+\z/

  @doc """
  Builds a forward geocoding request for `address` (a non-empty string, or `nil` with the
  `:components` option) and the options `:components`, `:bounds`, `:language` and `:region`.

  Parameters are the address, then the options in that order, never contain the API key and
  are not URL-encoded.
  """
  @spec geocode(term(), term()) :: {:ok, t()} | {:error, Error.t()}
  def geocode(address, opts) do
    with :ok <- Input.check_options(opts, @geocode_keys),
         {:ok, address_params} <- address_params(address, opts),
         {:ok, option_params} <- option_params(opts, @geocode_keys) do
      {:ok, %{path: @path, params: address_params ++ option_params}}
    end
  end

  @doc """
  Builds a reverse geocoding request for a `{latitude, longitude}` pair and the options
  `:result_type`, `:location_type`, `:language` and `:region`.
  """
  @spec reverse_geocode(term(), term()) :: {:ok, t()} | {:error, Error.t()}
  def reverse_geocode(lat_lng, opts) do
    with :ok <- Input.check_options(opts, @reverse_keys),
         {:ok, lat_lng} <-
           lat_lng |> Input.lat_lng() |> or_error({:invalid_request, :expected_location}),
         {:ok, option_params} <- option_params(opts, @reverse_keys) do
      {:ok, %{path: @path, params: [{"latlng", lat_lng_param(lat_lng)} | option_params]}}
    end
  end

  @doc """
  Builds a place geocoding request for a place ID (letters, digits, `_` and `-`) and the
  `reverse_geocode/2` options.
  """
  @spec geocode_place(term(), term()) :: {:ok, t()} | {:error, Error.t()}
  def geocode_place(place_id, opts) do
    with :ok <- Input.check_options(opts, @reverse_keys),
         {:ok, place_id} <-
           place_id |> place_id() |> or_error({:invalid_request, :expected_place_id}),
         {:ok, option_params} <- option_params(opts, @reverse_keys) do
      {:ok, %{path: @path, params: [{"place_id", place_id} | option_params]}}
    end
  end

  defp address_params(nil, opts) do
    if Keyword.has_key?(opts, :components),
      do: {:ok, []},
      else: Input.error({:invalid_request, :expected_address_or_components})
  end

  defp address_params(address, _opts) do
    with {:ok, text} <-
           address
           |> Input.text()
           |> or_error({:invalid_request, :expected_address_or_components}),
         do: {:ok, [{"address", text}]}
  end

  defp place_id(place_id) when is_binary(place_id) do
    if place_id =~ @place_id, do: {:ok, place_id}, else: :error
  end

  defp place_id(_place_id), do: :error

  defp option_params(opts, keys) do
    keys
    |> Enum.filter(&Keyword.has_key?(opts, &1))
    |> collect(&option_param(&1, Keyword.fetch!(opts, &1)))
  end

  defp option_param(key, value) do
    with {:ok, param} <- key |> option_value(value) |> or_error({:invalid_option, key}),
         do: {:ok, {Atom.to_string(key), param}}
  end

  defp option_value(:components, [_ | _] = components) do
    if Keyword.keyword?(components) and single_components?(components),
      do: components |> collect(&component/1) |> join(),
      else: :error
  end

  defp option_value(:bounds, {south_west, north_east}) do
    with {:ok, south_west} <- bound(south_west),
         {:ok, north_east} <- bound(north_east),
         do: {:ok, south_west <> "|" <> north_east}
  end

  defp option_value(:result_type, [_ | _] = types),
    do: types |> collect(&plain_text(&1, ["|"])) |> join()

  defp option_value(:location_type, [_ | _] = types),
    do: types |> collect(&location_type/1) |> join()

  defp option_value(key, text) when key in [:language, :region], do: Input.text(text)
  defp option_value(_key, _value), do: :error

  defp single_components?(components),
    do: Enum.all?(@single_component_keys, &(length(Keyword.get_values(components, &1)) <= 1))

  defp component({key, value}) when key in @component_keys do
    with {:ok, text} <- plain_text(value, ["|", ":"]), do: {:ok, "#{key}:#{text}"}
  end

  defp component(_component), do: :error

  defp bound(lat_lng) do
    case Input.lat_lng(lat_lng) do
      {:ok, lat_lng} -> {:ok, lat_lng_param(lat_lng)}
      _error -> :error
    end
  end

  defp location_type(type) when type in @location_types,
    do: {:ok, type |> Atom.to_string() |> String.upcase()}

  defp location_type(_type), do: :error

  defp plain_text(value, reserved) do
    with {:ok, text} <- Input.text(value) do
      if String.contains?(text, reserved), do: :error, else: {:ok, text}
    end
  end

  defp lat_lng_param({lat, lng}), do: Input.format_number(lat) <> "," <> Input.format_number(lng)

  defp join({:ok, values}), do: {:ok, Enum.join(values, "|")}
  defp join(:error), do: :error

  defp or_error(:error, details), do: Input.error(details)
  defp or_error(result, _details), do: result

  defp collect(items, fun), do: collect(items, fun, [])

  defp collect([], _fun, acc), do: {:ok, Enum.reverse(acc)}

  defp collect([item | items], fun, acc) do
    case fun.(item) do
      {:ok, value} -> collect(items, fun, [value | acc])
      error -> error
    end
  end

  defp collect(_improper_tail, _fun, _acc), do: :error
end
