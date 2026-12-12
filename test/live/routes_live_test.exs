# Live S10 checks for the Routes API and the legacy body-status classification.
# Run:     MAPS_API_KEY=... mix test --only live test/live/routes_live_test.exs
#          add MAPS_LEGACY=1 to also run L6 (needs the legacy Directions API).
# Enable:  Routes API; Directions API (legacy) only for L6.
# Cost:    2 Compute Routes Essentials requests + 4 Compute Route Matrix Essentials elements,
#          inside the monthly free usage; invalid-key calls (L4-L6) are rejected and not billed.
defmodule ExMaps.RoutesLiveTest do
  use ExMaps.LiveCase, async: false

  alias ExMaps.{Error, HTTP, Routes, TestEnv}

  @moduletag :live

  @route %{origin: "Warszawa", destination: "Łódź"}
  @matrix %{origins: ["Warszawa", "Kraków"], destinations: ["Łódź", "Gdańsk"]}
  @waypoints ["Warszawa", "Kraków", "Łódź", "Gdańsk", "New York"]
  @mask_fields ["distanceMeters", "duration", "polyline"]
  @legacy_skip if System.get_env("MAPS_LEGACY") == "1",
                 do: false,
                 else: "set MAPS_LEGACY=1 to run (needs the legacy Directions API enabled)"

  test "L1 compute_routes returns routes with the default mask fields" do
    result = Routes.compute_routes(@route, travel_mode: :drive)

    report(:l1_compute_routes, routes_facts(result))
    assert {:ok, %{"routes" => [_ | _]}} = result
  end

  test "L2 compute_routes without a drivable route" do
    result =
      Routes.compute_routes(%{origin: "Warszawa", destination: "New York"}, travel_mode: :drive)

    report(:l2_no_route, routes_facts(result))
    assert {_tag, _value} = result
  end

  test "L3 compute_route_matrix with route_modifiers and language_code" do
    {:ok, built} =
      Routes.Request.compute_route_matrix(@matrix,
        travel_mode: :drive,
        route_modifiers: [avoid_tolls: true],
        language_code: "pl"
      )

    raw = HTTP.post_json(built.path, built.body, built.field_mask)

    report(:l3_matrix_options, Map.merge(raw_matrix_facts(raw), matrix_facts(raw)))
    assert {:ok, [_ | _]} = Routes.Response.matrix(raw)
  end

  test "L4 compute_routes with an invalid key" do
    TestEnv.put_env(:api_key, "INVALID")

    result = Routes.compute_routes(@route, travel_mode: :drive)

    report(:l4_routes_invalid_key, routes_facts(result))
    assert {:error, %Error{}} = result
  end

  test "L5 compute_route_matrix with an invalid key" do
    TestEnv.put_env(:api_key, "INVALID")

    {:ok, built} =
      Routes.Request.compute_route_matrix(%{origins: ["Warszawa"], destinations: ["Łódź"]},
        travel_mode: :drive
      )

    raw = HTTP.post_json(built.path, built.body, built.field_mask)

    report(:l5_matrix_invalid_key, Map.merge(raw_matrix_facts(raw), matrix_facts(raw)))
    assert {:error, %Error{}} = Routes.Response.matrix(raw)
  end

  @tag skip: @legacy_skip
  test "L6 legacy get_directions with an invalid key" do
    TestEnv.put_env(:api_key, "INVALID")

    result = ExMaps.get_directions([@route])

    report(:l6_legacy_invalid_key, Enum.map(result, &legacy_facts/1))
    assert [{:error, %Error{}}] = result
  end

  defp routes_facts({:ok, %{"routes" => [route | _] = routes}}),
    do: %{
      routes: length(routes),
      route_keys: route |> Map.keys() |> Enum.sort(),
      mask_fields_present: Enum.all?(@mask_fields, &Map.has_key?(route, &1)),
      encoded_polyline: is_binary(get_in(route, ["polyline", "encodedPolyline"]))
    }

  defp routes_facts({:ok, body}),
    do: %{empty_object: body == %{}, body_keys: body |> Map.keys() |> Enum.sort()}

  defp routes_facts({:error, error}), do: %{error: redacted_error(error)}

  defp raw_matrix_facts({:ok, status, body}) do
    decoded = JSON.decode(body)
    Map.merge(%{http_status: status, body_shape: body_shape(decoded)}, index_facts(decoded))
  end

  defp raw_matrix_facts({:error, reason}), do: %{transport_error: reason}

  defp index_facts({:ok, [_ | _] = elements}) do
    objects = Enum.filter(elements, &is_map/1)

    %{
      elements: length(elements),
      without_origin_index: Enum.count(objects, &(not Map.has_key?(&1, "originIndex"))),
      without_destination_index: Enum.count(objects, &(not Map.has_key?(&1, "destinationIndex"))),
      conditions: objects |> Enum.map(& &1["condition"]) |> Enum.frequencies()
    }
  end

  defp index_facts(_decoded), do: %{}

  defp matrix_facts(raw) do
    case Routes.Response.matrix(raw) do
      {:ok, _elements} ->
        %{accepted: true}

      {:error, error} ->
        %{accepted: false, error: redacted_error(error)}
    end
  end

  defp redacted_error(error) do
    summary = error_summary(error, :with_message)
    %{summary | message: String.replace(summary.message, @waypoints, "<waypoint>")}
  end

  defp legacy_facts({:ok, body}), do: %{status: body["status"]}
  defp legacy_facts({:error, error}), do: %{error: redacted_error(error)}
end
