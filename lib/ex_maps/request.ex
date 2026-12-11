defmodule ExMaps.Request do
  @moduledoc false

  @type service :: :directions | :distance_matrix
  @type param :: {String.t(), String.t()}
  @type t :: %{path: String.t(), params: [param()]}
  @type error ::
          {:invalid_request,
           :expected_origin_and_destination
           | :expected_origins_and_destinations
           | :invalid_coordinates
           | :expected_keyword_options}
          | {:unknown_option, atom()}
          | {:invalid_option, atom()}
          | :unsupported_output_format

  @paths %{
    directions: "/maps/api/directions/json",
    distance_matrix: "/maps/api/distancematrix/json"
  }

  @option_keys [
    :mode,
    :optimize_waypoints,
    :waypoints,
    :alternatives,
    :avoid,
    :language,
    :units,
    :region,
    :arrival_time,
    :departure_time,
    :traffic_model,
    :transit_mode,
    :transit_routing_preference
  ]

  @accepted_option_keys @option_keys ++ [:max_concurrency, :timeout, :output_format, :protocol]

  @enum_options %{
    mode: [:driving, :walking, :bicycling, :transit],
    units: [:metric, :imperial],
    traffic_model: [:best_guess, :pessimistic, :optimistic],
    transit_mode: [:bus, :subway, :train, :tram, :rail],
    transit_routing_preference: [:less_walking, :fewer_transfers]
  }

  @avoid_values [:tolls, :highways, :ferries, :indoor]

  @doc """
  Builds the path and query parameters of a single `service` request.

  Directions expects `%{origin: waypoint, destination: waypoint}`; Distance Matrix expects
  `%{origins: [waypoint, ...], destinations: [waypoint, ...]}`. A waypoint is a string, a
  `{lat, lng}` pair of numbers or `%{place_id: id}`.

  After the item shape, `options` must be a keyword list
  (`{:error, {:invalid_request, :expected_keyword_options}}`) whose keys are all supported: the
  first other key returns `{:error, {:unknown_option, key}}`. `:protocol` is accepted and has no
  effect. Invalid values of supported options return `{:error, {:invalid_option, key}}`;
  `output_format: :xml` returns `{:error, :unsupported_output_format}`.

  Parameters are in a fixed order, never contain the API key and are not URL-encoded; the
  HTTP boundary adds the key and encodes them with `URI.encode_query(params, :rfc3986)`.

  ## Examples

      iex> ExMaps.Request.build(:directions, %{origin: {52, 21.5}, destination: "Łódź"}, units: :metric)
      {:ok,
       %{
         path: "/maps/api/directions/json",
         params: [{"origin", "52,21.5"}, {"destination", "Łódź"}, {"units", "metric"}]
       }}

      iex> ExMaps.Request.build(:directions, %{origins: ["A"], destinations: ["B"]}, [])
      {:error, {:invalid_request, :expected_origin_and_destination}}

  """
  @spec build(service(), term(), list()) :: {:ok, t()} | {:error, error()}
  def build(service, coordinates, options)
      when is_map_key(@paths, service) and is_list(options) do
    with {:ok, required} <- required_params(service, coordinates),
         :ok <- validate_keyword(options),
         :ok <- reject_unknown_keys(options),
         :ok <- validate_output_format(Keyword.get(options, :output_format)),
         {:ok, optional} <- collect(@option_keys, &option_param(&1, options)) do
      {:ok, %{path: Map.fetch!(@paths, service), params: required ++ optional}}
    end
  end

  defp required_params(:directions, %{origin: origin, destination: destination}) do
    collect(
      [{"origin", [origin]}, {"destination", [destination]}],
      &required_param(&1, :expected_origin_and_destination)
    )
  end

  defp required_params(:directions, _coordinates),
    do: {:error, {:invalid_request, :expected_origin_and_destination}}

  defp required_params(:distance_matrix, %{
         origins: [_ | _] = origins,
         destinations: [_ | _] = destinations
       }) do
    collect(
      [{"origins", origins}, {"destinations", destinations}],
      &required_param(&1, :expected_origins_and_destinations)
    )
  end

  defp required_params(:distance_matrix, _coordinates),
    do: {:error, {:invalid_request, :expected_origins_and_destinations}}

  defp required_param({name, waypoints}, shape_error) do
    case encode_waypoints(waypoints) do
      {:ok, value} -> {:ok, {name, value}}
      {:error, reason} -> {:error, {:invalid_request, reason}}
      :error -> {:error, {:invalid_request, shape_error}}
    end
  end

  defp validate_keyword(options) do
    if Keyword.keyword?(options),
      do: :ok,
      else: {:error, {:invalid_request, :expected_keyword_options}}
  end

  defp reject_unknown_keys(options) do
    options
    |> Keyword.keys()
    |> Enum.reject(&(&1 in @accepted_option_keys))
    |> unknown_keys()
  end

  defp unknown_keys([]), do: :ok
  defp unknown_keys([key | _keys]), do: {:error, {:unknown_option, key}}

  defp validate_output_format(format) when format in [nil, :json], do: :ok
  defp validate_output_format(:xml), do: {:error, :unsupported_output_format}
  defp validate_output_format(_format), do: {:error, {:invalid_option, :output_format}}

  defp option_param(key, options) do
    case option_value(key, Keyword.get(options, key), options) do
      {:ok, nil} -> {:ok, nil}
      {:ok, value} -> {:ok, {Atom.to_string(key), value}}
      {:error, reason} -> {:error, {:invalid_request, reason}}
      :error -> {:error, {:invalid_option, key}}
    end
  end

  defp option_value(_key, nil, _options), do: {:ok, nil}
  defp option_value(:optimize_waypoints, value, _options) when is_boolean(value), do: {:ok, nil}

  defp option_value(:waypoints, waypoints, options) when is_list(waypoints),
    do: waypoints_value(waypoints, Keyword.get(options, :optimize_waypoints) == true)

  defp option_value(:alternatives, true, _options), do: {:ok, "true"}
  defp option_value(:alternatives, false, _options), do: {:ok, nil}
  defp option_value(:avoid, [], _options), do: {:ok, nil}

  defp option_value(:avoid, avoid, _options) when is_list(avoid) do
    if Enum.all?(avoid, &(&1 in @avoid_values)),
      do: {:ok, Enum.map_join(avoid, "|", &Atom.to_string/1)},
      else: :error
  end

  defp option_value(key, value, _options)
       when key in [:language, :region] and is_binary(value) and value != "",
       do: {:ok, value}

  defp option_value(key, value, _options)
       when key in [:arrival_time, :departure_time] and is_integer(value) and value >= 0,
       do: {:ok, Integer.to_string(value)}

  defp option_value(key, %DateTime{} = value, options)
       when key in [:arrival_time, :departure_time],
       do: option_value(key, DateTime.to_unix(value), options)

  defp option_value(:departure_time, :now, _options), do: {:ok, "now"}

  defp option_value(key, value, _options)
       when is_map_key(@enum_options, key) and is_atom(value) do
    if value in Map.fetch!(@enum_options, key), do: {:ok, Atom.to_string(value)}, else: :error
  end

  defp option_value(_key, _value, _options), do: :error

  defp waypoints_value(waypoints, optimize_option?) do
    {flags, places} = Enum.split_with(waypoints, &match?({:optimize, _}, &1))

    with :ok <- validate_optimize_flags(flags),
         {:ok, encoded} <- encode_waypoints(places) do
      {:ok, optimized_waypoints(encoded, optimize_option? or {:optimize, true} in flags)}
    end
  end

  defp validate_optimize_flags(flags) do
    if Enum.all?(flags, fn {:optimize, flag} -> is_boolean(flag) end), do: :ok, else: :error
  end

  defp optimized_waypoints("", _optimize?), do: nil
  defp optimized_waypoints(encoded, true), do: "optimize:true|" <> encoded
  defp optimized_waypoints(encoded, false), do: encoded

  defp encode_waypoints(waypoints) do
    with {:ok, encoded} <- collect(waypoints, &encode_waypoint/1) do
      {:ok, Enum.join(encoded, "|")}
    end
  end

  defp encode_waypoint(waypoint) when is_binary(waypoint), do: {:ok, waypoint}

  defp encode_waypoint(waypoint) when is_atom(waypoint) and waypoint not in [nil, true, false],
    do: {:ok, Atom.to_string(waypoint)}

  defp encode_waypoint(%{place_id: place_id}) when is_binary(place_id),
    do: {:ok, "place_id:" <> place_id}

  defp encode_waypoint({lat, lng})
       when is_number(lat) and is_number(lng) and lat >= -90 and lat <= 90 and lng >= -180 and
              lng <= 180,
       do: {:ok, format_number(lat) <> "," <> format_number(lng)}

  defp encode_waypoint({lat, lng}) when is_number(lat) and is_number(lng),
    do: {:error, :invalid_coordinates}

  defp encode_waypoint(_waypoint), do: :error

  defp format_number(number) when is_integer(number), do: Integer.to_string(number)

  defp format_number(number) do
    number
    |> :erlang.float_to_binary(decimals: 7)
    |> String.trim_trailing("0")
    |> String.trim_trailing(".")
    |> drop_negative_zero()
  end

  defp drop_negative_zero("-0"), do: "0"
  defp drop_negative_zero(formatted), do: formatted

  defp collect(items, fun) do
    items
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, acc} ->
      case fun.(item) do
        {:ok, nil} -> {:cont, {:ok, acc}}
        {:ok, value} -> {:cont, {:ok, [value | acc]}}
        error -> {:halt, error}
      end
    end)
    |> reverse_collected()
  end

  defp reverse_collected({:ok, values}), do: {:ok, Enum.reverse(values)}
  defp reverse_collected(error), do: error
end
