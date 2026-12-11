defmodule ExMaps.Routes.Request do
  @moduledoc false

  alias ExMaps.Error

  @type routes_request :: %{origin: ExMaps.waypoint(), destination: ExMaps.waypoint()}
  @type matrix_request :: %{
          origins: [ExMaps.waypoint(), ...],
          destinations: [ExMaps.waypoint(), ...]
        }
  @type built :: %{path: String.t(), body: %{String.t() => term()}, field_mask: String.t()}

  @routes_path "/directions/v2:computeRoutes"
  @matrix_path "/distanceMatrix/v2:computeRouteMatrix"

  @routes_keys [
    :travel_mode,
    :routing_preference,
    :intermediates,
    :optimize_waypoint_order,
    :compute_alternative_routes,
    :route_modifiers,
    :departure_time,
    :arrival_time,
    :traffic_model,
    :transit_preferences,
    :units,
    :language_code,
    :region_code,
    :fields
  ]

  @matrix_keys @routes_keys --
                 [:intermediates, :optimize_waypoint_order, :compute_alternative_routes]

  @json_keys %{
    travel_mode: "travelMode",
    routing_preference: "routingPreference",
    intermediates: "intermediates",
    optimize_waypoint_order: "optimizeWaypointOrder",
    compute_alternative_routes: "computeAlternativeRoutes",
    route_modifiers: "routeModifiers",
    departure_time: "departureTime",
    arrival_time: "arrivalTime",
    traffic_model: "trafficModel",
    transit_preferences: "transitPreferences",
    units: "units",
    language_code: "languageCode",
    region_code: "regionCode"
  }

  @enums %{
    travel_mode: [:drive, :walk, :bicycle, :two_wheeler, :transit],
    routing_preference: [:traffic_unaware, :traffic_aware, :traffic_aware_optimal],
    traffic_model: [:best_guess, :pessimistic, :optimistic],
    units: [:metric, :imperial]
  }

  @flags [:optimize_waypoint_order, :compute_alternative_routes]
  @times [:departure_time, :arrival_time]
  @texts [:language_code, :region_code]

  @modifiers %{
    avoid_tolls: "avoidTolls",
    avoid_highways: "avoidHighways",
    avoid_ferries: "avoidFerries",
    avoid_indoor: "avoidIndoor"
  }

  @transit_modes [:bus, :subway, :train, :light_rail, :rail]
  @transit_routing_preferences [:less_walking, :fewer_transfers]

  @routes_rules [
    :routing_preference_mode,
    :traffic_model,
    :arrival_with_departure,
    :arrival_time_mode,
    :transit_preferences_mode,
    :transit_intermediates,
    :optimize_traffic_aware_optimal,
    :alternatives_intermediates,
    :avoid_road_features_mode,
    :avoid_indoor_mode
  ]

  @matrix_rules @routes_rules --
                  [
                    :transit_intermediates,
                    :optimize_traffic_aware_optimal,
                    :alternatives_intermediates
                  ]

  @routes_fields ["routes.duration", "routes.distanceMeters", "routes.polyline.encodedPolyline"]
  @matrix_fields [
    "originIndex",
    "destinationIndex",
    "status",
    "condition",
    "distanceMeters",
    "duration"
  ]

  @optimize_required [{"routes.optimizedIntermediateWaypointIndex", ["*", "routes", "routes.*"]}]
  @matrix_required [{"originIndex", ["*"]}, {"destinationIndex", ["*"]}, {"status", ["*"]}]

  @doc """
  Builds a `computeRoutes` request from `%{origin: waypoint, destination: waypoint}` and options.

  A waypoint is a non-empty address string, a `{latitude, longitude}` pair of numbers or
  `%{place_id: id}`. Returns the path, a JSON-ready body with string keys and the response
  field mask, or `{:error, %ExMaps.Error{reason: :invalid_input}}` for any invalid input.

  Options (an absent option is not sent and Google applies its default; `nil` is invalid):

    * `:travel_mode` - `:drive`, `:walk`, `:bicycle`, `:two_wheeler` or `:transit`
    * `:routing_preference` - `:traffic_unaware`, `:traffic_aware` or `:traffic_aware_optimal`;
      only with `:drive` or `:two_wheeler`
    * `:intermediates` - a list of at most 25 waypoints; not with `:transit`
    * `:optimize_waypoint_order` - boolean; not with `:traffic_aware_optimal`
    * `:compute_alternative_routes` - boolean; not with intermediates
    * `:route_modifiers` - keyword list of `:avoid_tolls`, `:avoid_highways`, `:avoid_ferries`
      (`:drive` and `:two_wheeler` only) and `:avoid_indoor` (`:walk` only) booleans
    * `:departure_time`, `:arrival_time` - `DateTime` or Unix seconds, sent in UTC truncated to
      seconds; not both, and `:arrival_time` only with `:transit`
    * `:traffic_model` - `:best_guess`, `:pessimistic` or `:optimistic`; only with
      `:traffic_aware_optimal` and `:drive`
    * `:transit_preferences` - keyword list of `:allowed_travel_modes` (a non-empty list of
      `:bus`, `:subway`, `:train`, `:light_rail`, `:rail`) and `:routing_preference`
      (`:less_walking` or `:fewer_transfers`); only with `:transit`
    * `:units` - `:metric` or `:imperial`
    * `:language_code`, `:region_code` - non-empty strings
    * `:fields` - a non-empty list of field paths replacing the default mask
      `routes.duration,routes.distanceMeters,routes.polyline.encodedPolyline`; `"*"` is
      accepted but returns every field and costs more

  With `optimize_waypoint_order: true`, `routes.optimizedIntermediateWaypointIndex` is
  appended to the mask unless it is already covered. Past departure times and the transit
  time window are not checked locally; Google enforces them.

  ## Examples

      iex> ExMaps.Routes.Request.compute_routes(%{origin: "Warszawa", destination: {51.7592, 19.456}}, travel_mode: :drive)
      {:ok,
       %{
         path: "/directions/v2:computeRoutes",
         body: %{
           "origin" => %{"address" => "Warszawa"},
           "destination" => %{"location" => %{"latLng" => %{"latitude" => 51.7592, "longitude" => 19.456}}},
           "travelMode" => "DRIVE"
         },
         field_mask: "routes.duration,routes.distanceMeters,routes.polyline.encodedPolyline"
       }}

      iex> ExMaps.Routes.Request.compute_routes(%{origin: "A", destination: "B"}, mode: :driving)
      {:error, %ExMaps.Error{reason: :invalid_input, details: {:unknown_option, :mode}, message: "unknown option :mode"}}

  """
  @spec compute_routes(term(), term()) :: {:ok, built()} | {:error, Error.t()}
  def compute_routes(request, opts) do
    with :ok <- check_options(opts, @routes_keys),
         {:ok, origin, destination} <- routes_waypoints(request),
         {:ok, values} <- option_values(opts, @routes_keys),
         :ok <- check_rules(opts, @routes_rules),
         :ok <- check_intermediates(opts) do
      {:ok,
       %{
         path: @routes_path,
         body: routes_body(origin, destination, values),
         field_mask: routes_mask(opts)
       }}
    end
  end

  @doc """
  Builds a `computeRouteMatrix` request from
  `%{origins: [waypoint, ...], destinations: [waypoint, ...]}` and options.

  Accepts the `compute_routes/2` options except `:intermediates`, `:optimize_waypoint_order`
  and `:compute_alternative_routes`, with the same rules. `:route_modifiers` is set on every
  origin; Google's documentation is contradictory on whether the matrix honours it.

  The request may have at most 625 elements (origins x destinations), or 100 with `:transit`
  or `:traffic_aware_optimal`, and at most 50 origins and destinations given as an address or
  place ID. The default mask is
  `originIndex,destinationIndex,status,condition,distanceMeters,duration`; `originIndex`,
  `destinationIndex` and `status` are appended to a `:fields` mask unless already present.

  ## Examples

      iex> ExMaps.Routes.Request.compute_route_matrix(%{origins: ["Warszawa"], destinations: [{51.7592, 19.456}]}, [])
      {:ok,
       %{
         path: "/distanceMatrix/v2:computeRouteMatrix",
         body: %{
           "origins" => [%{"waypoint" => %{"address" => "Warszawa"}}],
           "destinations" => [%{"waypoint" => %{"location" => %{"latLng" => %{"latitude" => 51.7592, "longitude" => 19.456}}}}]
         },
         field_mask: "originIndex,destinationIndex,status,condition,distanceMeters,duration"
       }}

      iex> ExMaps.Routes.Request.compute_route_matrix(%{origins: [], destinations: ["B"]}, [])
      {:error, %ExMaps.Error{reason: :invalid_input, details: {:invalid_request, :expected_origins_and_destinations}, message: "expected %{origins: [waypoint, ...], destinations: [waypoint, ...]}"}}

  """
  @spec compute_route_matrix(term(), term()) :: {:ok, built()} | {:error, Error.t()}
  def compute_route_matrix(request, opts) do
    with :ok <- check_options(opts, @matrix_keys),
         {:ok, origins, destinations} <- matrix_waypoints(request),
         {:ok, values} <- option_values(opts, @matrix_keys),
         :ok <- check_rules(opts, @matrix_rules),
         :ok <- check_elements(request, opts),
         :ok <- check_named_waypoints(request) do
      {:ok,
       %{
         path: @matrix_path,
         body: matrix_body(origins, destinations, values),
         field_mask: matrix_mask(opts)
       }}
    end
  end

  defp check_options(opts, allowed) do
    with :ok <- check_keyword(opts),
         :ok <- check_known(opts, allowed) do
      check_unique(opts)
    end
  end

  defp check_keyword(opts) do
    if Keyword.keyword?(opts),
      do: :ok,
      else: error({:invalid_request, :expected_keyword_options})
  end

  defp check_known(opts, allowed) do
    case Enum.reject(Keyword.keys(opts), &(&1 in allowed)) do
      [] -> :ok
      [key | _keys] -> error({:unknown_option, key})
    end
  end

  defp check_unique(opts) do
    case first_duplicate(Keyword.keys(opts), MapSet.new()) do
      :none ->
        :ok

      {:duplicate, key} ->
        error({:invalid_option, key}, "option #{inspect(key)} is given more than once")
    end
  end

  defp first_duplicate([], _seen), do: :none

  defp first_duplicate([key | keys], seen) do
    if MapSet.member?(seen, key),
      do: {:duplicate, key},
      else: first_duplicate(keys, MapSet.put(seen, key))
  end

  defp routes_waypoints(%{origin: origin, destination: destination} = request)
       when map_size(request) == 2 do
    shape = {:invalid_request, :expected_origin_and_destination}

    with {:ok, origin_json} <- origin |> waypoint_json() |> or_error(shape),
         {:ok, destination_json} <- destination |> waypoint_json() |> or_error(shape) do
      {:ok, origin_json, destination_json}
    end
  end

  defp routes_waypoints(_request),
    do: error({:invalid_request, :expected_origin_and_destination})

  defp matrix_waypoints(
         %{origins: [_ | _] = origins, destinations: [_ | _] = destinations} = request
       )
       when map_size(request) == 2 do
    shape = {:invalid_request, :expected_origins_and_destinations}

    with {:ok, origins_json} <- origins |> collect(&waypoint_json/1) |> or_error(shape),
         {:ok, destinations_json} <- destinations |> collect(&waypoint_json/1) |> or_error(shape) do
      {:ok, origins_json, destinations_json}
    end
  end

  defp matrix_waypoints(_request),
    do: error({:invalid_request, :expected_origins_and_destinations})

  defp waypoint_json(address) when is_binary(address) do
    with {:ok, text} <- text_json(address), do: {:ok, %{"address" => text}}
  end

  defp waypoint_json({lat, lng})
       when is_number(lat) and is_number(lng) and lat >= -90 and lat <= 90 and lng >= -180 and
              lng <= 180,
       do: {:ok, %{"location" => %{"latLng" => %{"latitude" => lat, "longitude" => lng}}}}

  defp waypoint_json({lat, lng}) when is_number(lat) and is_number(lng),
    do: error({:invalid_request, :invalid_coordinates})

  defp waypoint_json(%{place_id: place_id} = waypoint) when map_size(waypoint) == 1 do
    with {:ok, text} <- text_json(place_id), do: {:ok, %{"placeId" => text}}
  end

  defp waypoint_json(_waypoint), do: :error

  defp option_values(opts, keys) do
    with {:ok, pairs} <-
           keys |> Enum.filter(&Keyword.has_key?(opts, &1)) |> collect(&option_value(&1, opts)) do
      {:ok, for({key, json} <- pairs, json != nil, into: %{}, do: {key, json})}
    end
  end

  defp option_value(key, opts) do
    with {:ok, json} <-
           key |> option_json(Keyword.fetch!(opts, key)) |> or_error({:invalid_option, key}) do
      {:ok, {key, json}}
    end
  end

  defp option_json(key, value) when is_map_key(@enums, key),
    do: enum_json(value, Map.fetch!(@enums, key))

  defp option_json(:intermediates, waypoints) when is_list(waypoints),
    do: waypoints |> collect(&waypoint_json/1) |> nil_if_empty()

  defp option_json(key, true) when key in @flags, do: {:ok, true}
  defp option_json(key, false) when key in @flags, do: {:ok, nil}
  defp option_json(:route_modifiers, modifiers), do: nested_json(modifiers, &modifier_json/1)

  defp option_json(:transit_preferences, preferences),
    do: nested_json(preferences, &transit_preference_json/1)

  defp option_json(key, %DateTime{} = time) when key in @times,
    do: time |> DateTime.to_unix() |> time_json()

  defp option_json(key, seconds) when key in @times and is_integer(seconds),
    do: time_json(seconds)

  defp option_json(key, text) when key in @texts, do: text_json(text)
  defp option_json(:fields, [_ | _] = fields), do: collect(fields, &field_json/1)
  defp option_json(_key, _value), do: :error

  defp enum_json(value, allowed) do
    if value in allowed,
      do: {:ok, value |> Atom.to_string() |> String.upcase()},
      else: :error
  end

  defp nested_json(keyword, fun) do
    if Keyword.keyword?(keyword) and unique_keys?(keyword),
      do: keyword |> collect(fun) |> compact_map(),
      else: :error
  end

  defp unique_keys?(keyword), do: first_duplicate(Keyword.keys(keyword), MapSet.new()) == :none

  defp modifier_json({key, true}) when is_map_key(@modifiers, key),
    do: {:ok, {Map.fetch!(@modifiers, key), true}}

  defp modifier_json({key, false}) when is_map_key(@modifiers, key), do: {:ok, nil}
  defp modifier_json(_modifier), do: :error

  defp transit_preference_json({:allowed_travel_modes, [_ | _] = modes}) do
    with {:ok, json} <- collect(modes, &enum_json(&1, @transit_modes)) do
      {:ok, {"allowedTravelModes", json}}
    end
  end

  defp transit_preference_json({:routing_preference, preference}) do
    with {:ok, json} <- enum_json(preference, @transit_routing_preferences) do
      {:ok, {"routingPreference", json}}
    end
  end

  defp transit_preference_json(_preference), do: :error

  defp time_json(seconds) when seconds >= 0 do
    case DateTime.from_unix(seconds) do
      {:ok, time} -> {:ok, DateTime.to_iso8601(time)}
      {:error, _reason} -> :error
    end
  end

  defp time_json(_seconds), do: :error

  # Non-UTF-8 binaries are rejected because JSON encoding would raise on them.
  defp text_json(text) when is_binary(text) and text != "" do
    if String.valid?(text), do: {:ok, text}, else: :error
  end

  defp text_json(_text), do: :error

  defp field_json(path) when is_binary(path) do
    if path =~ ~r/\A[A-Za-z0-9_.*]+\z/, do: {:ok, path}, else: :error
  end

  defp field_json(_path), do: :error

  defp nil_if_empty({:ok, []}), do: {:ok, nil}
  defp nil_if_empty(result), do: result

  defp compact_map({:ok, pairs}), do: pairs |> Enum.reject(&is_nil/1) |> map_unless_empty()
  defp compact_map(error), do: error

  defp map_unless_empty([]), do: {:ok, nil}
  defp map_unless_empty(pairs), do: {:ok, Map.new(pairs)}

  defp check_rules(opts, rules) do
    opts
    |> Map.new()
    |> Map.put_new(:travel_mode, :drive)
    |> first_violation(rules)
    |> incompatible()
  end

  defp first_violation(context, rules), do: Enum.find_value(rules, &violation(&1, context))

  defp incompatible(nil), do: :ok
  defp incompatible({key, message}), do: error({:incompatible_option, key}, message)

  defp violation(:routing_preference_mode, %{routing_preference: _, travel_mode: mode})
       when mode not in [:drive, :two_wheeler],
       do:
         {:routing_preference,
          "routing_preference is allowed only with travel_mode :drive or :two_wheeler"}

  defp violation(:traffic_model, %{
         traffic_model: _,
         routing_preference: :traffic_aware_optimal,
         travel_mode: :drive
       }),
       do: nil

  defp violation(:traffic_model, %{traffic_model: _}),
    do:
      {:traffic_model,
       "traffic_model requires routing_preference :traffic_aware_optimal and travel_mode :drive"}

  defp violation(:arrival_with_departure, %{arrival_time: _, departure_time: _}),
    do: {:arrival_time, "arrival_time cannot be combined with departure_time"}

  defp violation(:arrival_time_mode, %{arrival_time: _, travel_mode: mode}) when mode != :transit,
    do: {:arrival_time, "arrival_time is allowed only with travel_mode :transit"}

  defp violation(:transit_preferences_mode, %{transit_preferences: [_ | _], travel_mode: mode})
       when mode != :transit,
       do: {:transit_preferences, "transit_preferences is allowed only with travel_mode :transit"}

  defp violation(:transit_intermediates, %{intermediates: [_ | _], travel_mode: :transit}),
    do: {:intermediates, "intermediates are not supported with travel_mode :transit"}

  defp violation(:optimize_traffic_aware_optimal, %{
         optimize_waypoint_order: true,
         routing_preference: :traffic_aware_optimal
       }),
       do:
         {:optimize_waypoint_order,
          "optimize_waypoint_order cannot be combined with routing_preference :traffic_aware_optimal"}

  defp violation(:alternatives_intermediates, %{
         compute_alternative_routes: true,
         intermediates: [_ | _]
       }),
       do:
         {:compute_alternative_routes,
          "compute_alternative_routes has no effect with intermediates"}

  defp violation(:avoid_road_features_mode, %{route_modifiers: modifiers, travel_mode: mode})
       when mode not in [:drive, :two_wheeler] do
    if Enum.any?([:avoid_tolls, :avoid_highways, :avoid_ferries], &(modifiers[&1] == true)),
      do:
        {:route_modifiers,
         "avoid_tolls, avoid_highways and avoid_ferries apply only to travel_mode :drive or :two_wheeler"}
  end

  defp violation(:avoid_indoor_mode, %{route_modifiers: modifiers, travel_mode: mode})
       when mode != :walk do
    if modifiers[:avoid_indoor] == true,
      do: {:route_modifiers, "avoid_indoor applies only to travel_mode :walk"}
  end

  defp violation(_rule, _context), do: nil

  defp check_intermediates(opts) do
    opts
    |> Keyword.get(:intermediates, [])
    |> length()
    |> check_limit(25, :intermediates, "at most 25 intermediates are allowed")
  end

  defp check_elements(%{origins: origins, destinations: destinations}, opts) do
    cap = element_cap(opts)

    check_limit(
      length(origins) * length(destinations),
      cap,
      :elements,
      "at most #{cap} elements (origins x destinations) are allowed"
    )
  end

  defp element_cap(opts) do
    if opts[:travel_mode] == :transit or opts[:routing_preference] == :traffic_aware_optimal,
      do: 100,
      else: 625
  end

  defp check_named_waypoints(%{origins: origins, destinations: destinations}) do
    (origins ++ destinations)
    |> Enum.count(&(not is_tuple(&1)))
    |> check_limit(
      50,
      :address_or_place_id_waypoints,
      "at most 50 origins and destinations given as an address or place ID are allowed"
    )
  end

  defp check_limit(count, max, _limit, _message) when count <= max, do: :ok

  defp check_limit(count, _max, limit, message),
    do: error({:limit_exceeded, limit}, "#{message}, got #{count}")

  defp routes_body(origin, destination, values) do
    values
    |> Map.delete(:fields)
    |> json_keys()
    |> Map.merge(%{"origin" => origin, "destination" => destination})
  end

  defp matrix_body(origins, destinations, values) do
    values
    |> Map.drop([:fields, :route_modifiers])
    |> json_keys()
    |> Map.merge(%{
      "origins" => Enum.map(origins, &matrix_origin(&1, values[:route_modifiers])),
      "destinations" => Enum.map(destinations, &%{"waypoint" => &1})
    })
  end

  defp matrix_origin(waypoint, nil), do: %{"waypoint" => waypoint}

  defp matrix_origin(waypoint, modifiers),
    do: %{"waypoint" => waypoint, "routeModifiers" => modifiers}

  defp json_keys(values),
    do: Map.new(values, fn {key, json} -> {Map.fetch!(@json_keys, key), json} end)

  defp routes_mask(opts) do
    opts
    |> Keyword.get(:fields, @routes_fields)
    |> append_required(optimize_required(opts[:optimize_waypoint_order]))
    |> Enum.join(",")
  end

  defp optimize_required(true), do: @optimize_required
  defp optimize_required(_optimize), do: []

  defp matrix_mask(opts) do
    opts
    |> Keyword.get(:fields, @matrix_fields)
    |> append_required(@matrix_required)
    |> Enum.join(",")
  end

  defp append_required(fields, required) do
    present = Enum.map(fields, &normalize_path/1)

    fields ++
      for {path, covers} <- required,
          not Enum.any?([path | covers], &(normalize_path(&1) in present)),
          do: path
  end

  defp normalize_path(path), do: path |> String.replace("_", "") |> String.downcase()

  defp or_error(:error, details), do: error(details)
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

  defp error(details), do: error(details, message(details))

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
