defmodule ExMaps.Routes.RequestTest do
  use ExUnit.Case, async: true

  alias ExMaps.Error
  alias ExMaps.Routes.Request

  doctest Request

  @r %{origin: "A", destination: "B"}
  @minimal %{"origin" => %{"address" => "A"}, "destination" => %{"address" => "B"}}
  @routes_mask "routes.duration,routes.distanceMeters,routes.polyline.encodedPolyline"
  @matrix_mask "originIndex,destinationIndex,status,condition,distanceMeters,duration"
  @secret_r %{origin: "SECRET_PLACE", destination: "SECRET_PLACE"}
  @secret_m %{origins: ["SECRET_PLACE"], destinations: ["SECRET_PLACE"]}

  defp ok!(result) do
    assert {:ok, %{path: _, body: body, field_mask: mask} = built} = result
    assert is_binary(Jason.encode!(body))
    assert is_binary(mask)
    built
  end

  defp details!(result) do
    assert {:error,
            %Error{
              reason: :invalid_input,
              details: details,
              message: message,
              http_status: nil,
              google_status: nil
            }} = result

    assert is_binary(message) and message != ""
    refute message =~ "SECRET"
    details
  end

  defp ll(n), do: for(i <- 1..n, do: {50 + i / 1000, 20})
  defp addr(n), do: List.duplicate("SECRET_PLACE", n)

  defp build(:routes, request, opts), do: Request.compute_routes(request, opts)
  defp build(:matrix, request, opts), do: Request.compute_route_matrix(request, opts)

  defp ok_request(:routes), do: @r
  defp ok_request(:matrix), do: %{origins: ["A"], destinations: ["B"]}

  defp secret_request(:routes), do: @secret_r
  defp secret_request(:matrix), do: @secret_m

  defp routes_body(opts), do: ok!(Request.compute_routes(@r, opts)).body

  defp matrix_body(request, opts), do: ok!(Request.compute_route_matrix(request, opts)).body

  defp matrix(origins, destinations, opts \\ []),
    do: Request.compute_route_matrix(%{origins: origins, destinations: destinations}, opts)

  describe "A. waypoints" do
    for {input, expected} <- [
          {"Park & Ride, Łódź", %{"address" => "Park & Ride, Łódź"}},
          {{52, 21}, %{"location" => %{"latLng" => %{"latitude" => 52, "longitude" => 21}}}},
          {{52.2297, 21.0122},
           %{"location" => %{"latLng" => %{"latitude" => 52.2297, "longitude" => 21.0122}}}},
          {{-90, 180}, %{"location" => %{"latLng" => %{"latitude" => -90, "longitude" => 180}}}},
          {{90.0, -180.0},
           %{"location" => %{"latLng" => %{"latitude" => 90.0, "longitude" => -180.0}}}},
          {%{place_id: "ChIJ"}, %{"placeId" => "ChIJ"}}
        ] do
      test "#{inspect(input)} is accepted" do
        assert ok!(
                 Request.compute_routes(
                   %{origin: unquote(Macro.escape(input)), destination: "B"},
                   []
                 )
               ).body["origin"] ==
                 unquote(Macro.escape(expected))
      end
    end

    for {input, expected} <- [
          {{91, 0}, {:invalid_request, :invalid_coordinates}},
          {{0, -180.5}, {:invalid_request, :invalid_coordinates}},
          {"", {:invalid_request, :expected_origin_and_destination}},
          {:warsaw, {:invalid_request, :expected_origin_and_destination}},
          {%{place_id: ""}, {:invalid_request, :expected_origin_and_destination}},
          {%{place_id: "X", name: "Y"}, {:invalid_request, :expected_origin_and_destination}},
          {{52, "21"}, {:invalid_request, :expected_origin_and_destination}},
          {52, {:invalid_request, :expected_origin_and_destination}},
          {<<0xFF>>, {:invalid_request, :expected_origin_and_destination}}
        ] do
      test "#{inspect(input)} is rejected" do
        assert details!(
                 Request.compute_routes(
                   %{origin: unquote(Macro.escape(input)), destination: "SECRET_PLACE"},
                   []
                 )
               ) == unquote(Macro.escape(expected))
      end
    end
  end

  describe "B. request shape" do
    for request <- [
          %{origins: ["SECRET_PLACE"], destinations: ["SECRET_PLACE"]},
          %{origin: "SECRET_PLACE"},
          %{origin: "SECRET_PLACE", destination: "SECRET_PLACE", intermediates: []},
          [origin: "SECRET_PLACE", destination: "SECRET_PLACE"],
          nil
        ] do
      test "compute_routes rejects #{inspect(request)}" do
        assert details!(Request.compute_routes(unquote(Macro.escape(request)), [])) ==
                 {:invalid_request, :expected_origin_and_destination}
      end
    end

    for request <- [
          %{origin: "SECRET_PLACE", destination: "SECRET_PLACE"},
          %{origins: "SECRET_PLACE", destinations: ["SECRET_PLACE"]},
          %{origins: [], destinations: ["SECRET_PLACE"]},
          %{origins: ["SECRET_PLACE"], destinations: []},
          %{origins: ["SECRET_PLACE"], destinations: [1]},
          %{origins: ["SECRET_PLACE"], destinations: ["SECRET_PLACE"], x: 1}
        ] do
      test "compute_route_matrix rejects #{inspect(request)}" do
        assert details!(Request.compute_route_matrix(unquote(Macro.escape(request)), [])) ==
                 {:invalid_request, :expected_origins_and_destinations}
      end
    end

    test "compute_route_matrix rejects out-of-range coordinates" do
      assert details!(matrix([{91, 0}], ["SECRET_PLACE"])) ==
               {:invalid_request, :invalid_coordinates}
    end
  end

  test "C. full compute_routes example" do
    assert Request.compute_routes(
             %{origin: "Park & Ride, Łódź", destination: {52.2297, 21.0122}},
             travel_mode: :drive,
             intermediates: ["Skierniewice", %{place_id: "ChIJX"}],
             route_modifiers: [avoid_tolls: true, avoid_ferries: false],
             departure_time: ~U[2026-12-11 10:00:00Z],
             language_code: "pl",
             region_code: "pl",
             units: :metric
           ) ==
             {:ok,
              %{
                path: "/directions/v2:computeRoutes",
                field_mask: @routes_mask,
                body: %{
                  "origin" => %{"address" => "Park & Ride, Łódź"},
                  "destination" => %{
                    "location" => %{"latLng" => %{"latitude" => 52.2297, "longitude" => 21.0122}}
                  },
                  "intermediates" => [%{"address" => "Skierniewice"}, %{"placeId" => "ChIJX"}],
                  "travelMode" => "DRIVE",
                  "routeModifiers" => %{"avoidTolls" => true},
                  "departureTime" => "2026-12-11T10:00:00Z",
                  "languageCode" => "pl",
                  "regionCode" => "pl",
                  "units" => "METRIC"
                }
              }}
  end

  test "D. minimal call" do
    assert ok!(Request.compute_routes(@r, [])) == %{
             path: "/directions/v2:computeRoutes",
             body: @minimal,
             field_mask: @routes_mask
           }
  end

  describe "E. option JSON" do
    for {opts, fragment} <-
          [
            {[travel_mode: :drive], %{"travelMode" => "DRIVE"}},
            {[travel_mode: :walk], %{"travelMode" => "WALK"}},
            {[travel_mode: :bicycle], %{"travelMode" => "BICYCLE"}},
            {[travel_mode: :two_wheeler], %{"travelMode" => "TWO_WHEELER"}},
            {[travel_mode: :transit], %{"travelMode" => "TRANSIT"}},
            {[routing_preference: :traffic_unaware], %{"routingPreference" => "TRAFFIC_UNAWARE"}},
            {[routing_preference: :traffic_aware], %{"routingPreference" => "TRAFFIC_AWARE"}},
            {[routing_preference: :traffic_aware_optimal],
             %{"routingPreference" => "TRAFFIC_AWARE_OPTIMAL"}},
            {[travel_mode: :two_wheeler, routing_preference: :traffic_aware],
             %{"travelMode" => "TWO_WHEELER", "routingPreference" => "TRAFFIC_AWARE"}},
            {[intermediates: []], %{}},
            {[intermediates: ["Berlin", {52.1, 13.4}, %{place_id: "PID"}]],
             %{
               "intermediates" => [
                 %{"address" => "Berlin"},
                 %{"location" => %{"latLng" => %{"latitude" => 52.1, "longitude" => 13.4}}},
                 %{"placeId" => "PID"}
               ]
             }},
            {[optimize_waypoint_order: true], %{"optimizeWaypointOrder" => true}},
            {[optimize_waypoint_order: false], %{}},
            {[compute_alternative_routes: true], %{"computeAlternativeRoutes" => true}},
            {[compute_alternative_routes: false], %{}},
            {[route_modifiers: [avoid_tolls: true, avoid_highways: true, avoid_ferries: true]],
             %{
               "routeModifiers" => %{
                 "avoidTolls" => true,
                 "avoidHighways" => true,
                 "avoidFerries" => true
               }
             }},
            {[travel_mode: :walk, route_modifiers: [avoid_indoor: true]],
             %{"travelMode" => "WALK", "routeModifiers" => %{"avoidIndoor" => true}}},
            {[route_modifiers: [avoid_tolls: false]], %{}},
            {[route_modifiers: []], %{}},
            {[departure_time: 1_796_983_200], %{"departureTime" => "2026-12-11T10:00:00Z"}},
            {[departure_time: ~U[2026-12-11 10:00:00.999Z]],
             %{"departureTime" => "2026-12-11T10:00:00Z"}},
            {[
               departure_time: %DateTime{
                 year: 2026,
                 month: 12,
                 day: 11,
                 hour: 11,
                 minute: 0,
                 second: 0,
                 microsecond: {0, 0},
                 time_zone: "Europe/Warsaw",
                 zone_abbr: "CET",
                 utc_offset: 3600,
                 std_offset: 0
               }
             ], %{"departureTime" => "2026-12-11T10:00:00Z"}},
            {[departure_time: 0], %{"departureTime" => "1970-01-01T00:00:00Z"}},
            {[travel_mode: :transit, arrival_time: ~U[2026-12-11 10:00:00Z]],
             %{"travelMode" => "TRANSIT", "arrivalTime" => "2026-12-11T10:00:00Z"}},
            {[routing_preference: :traffic_aware_optimal, traffic_model: :pessimistic],
             %{"routingPreference" => "TRAFFIC_AWARE_OPTIMAL", "trafficModel" => "PESSIMISTIC"}},
            {[
               travel_mode: :drive,
               routing_preference: :traffic_aware_optimal,
               traffic_model: :pessimistic
             ],
             %{
               "travelMode" => "DRIVE",
               "routingPreference" => "TRAFFIC_AWARE_OPTIMAL",
               "trafficModel" => "PESSIMISTIC"
             }},
            {[
               travel_mode: :transit,
               transit_preferences: [
                 allowed_travel_modes: [:bus, :light_rail],
                 routing_preference: :less_walking
               ]
             ],
             %{
               "travelMode" => "TRANSIT",
               "transitPreferences" => %{
                 "allowedTravelModes" => ["BUS", "LIGHT_RAIL"],
                 "routingPreference" => "LESS_WALKING"
               }
             }},
            {[travel_mode: :transit, transit_preferences: [routing_preference: :fewer_transfers]],
             %{
               "travelMode" => "TRANSIT",
               "transitPreferences" => %{"routingPreference" => "FEWER_TRANSFERS"}
             }},
            {[transit_preferences: []], %{}},
            {[travel_mode: :walk, transit_preferences: []], %{"travelMode" => "WALK"}},
            {[units: :metric], %{"units" => "METRIC"}},
            {[units: :imperial], %{"units" => "IMPERIAL"}},
            {[language_code: "en-GB", region_code: "de"],
             %{"languageCode" => "en-GB", "regionCode" => "de"}}
          ] do
      test "#{inspect(opts)}" do
        assert routes_body(unquote(Macro.escape(opts))) ==
                 Map.merge(@minimal, unquote(Macro.escape(fragment)))
      end
    end

    test "option order does not change the result" do
      assert ok!(Request.compute_routes(@r, units: :metric, language_code: "pl")) ==
               ok!(Request.compute_routes(@r, language_code: "pl", units: :metric))
    end
  end

  describe "F. matrix" do
    test "F1. full example" do
      assert Request.compute_route_matrix(
               %{
                 origins: ["Warszawa", {51.7592, 19.456}],
                 destinations: [%{place_id: "ChIJAZ-GmmbMHkcR_NPqiCq-8HI"}, "Kraków"]
               },
               travel_mode: :drive,
               routing_preference: :traffic_aware
             ) ==
               {:ok,
                %{
                  path: "/distanceMatrix/v2:computeRouteMatrix",
                  field_mask: @matrix_mask,
                  body: %{
                    "origins" => [
                      %{"waypoint" => %{"address" => "Warszawa"}},
                      %{
                        "waypoint" => %{
                          "location" => %{
                            "latLng" => %{"latitude" => 51.7592, "longitude" => 19.456}
                          }
                        }
                      }
                    ],
                    "destinations" => [
                      %{"waypoint" => %{"placeId" => "ChIJAZ-GmmbMHkcR_NPqiCq-8HI"}},
                      %{"waypoint" => %{"address" => "Kraków"}}
                    ],
                    "travelMode" => "DRIVE",
                    "routingPreference" => "TRAFFIC_AWARE"
                  }
                }}
    end

    test "F2. transit options" do
      body =
        matrix_body(%{origins: [{52.23, 21.01}], destinations: [{52.4, 16.93}]},
          travel_mode: :transit,
          arrival_time: 1_796_983_200,
          transit_preferences: [
            allowed_travel_modes: [:train, :rail],
            routing_preference: :fewer_transfers
          ],
          units: :imperial,
          language_code: "en-GB",
          region_code: "pl"
        )

      assert %{
               "travelMode" => "TRANSIT",
               "arrivalTime" => "2026-12-11T10:00:00Z",
               "transitPreferences" => %{
                 "allowedTravelModes" => ["TRAIN", "RAIL"],
                 "routingPreference" => "FEWER_TRANSFERS"
               },
               "units" => "IMPERIAL",
               "languageCode" => "en-GB",
               "regionCode" => "pl"
             } = body
    end

    test "F3. traffic model and departure time" do
      assert %{"trafficModel" => "OPTIMISTIC", "departureTime" => "1970-01-01T00:00:00Z"} =
               matrix_body(@secret_m,
                 routing_preference: :traffic_aware_optimal,
                 traffic_model: :optimistic,
                 departure_time: 0
               )
    end

    test "F4. route modifiers are set on every origin only" do
      assert matrix_body(%{origins: ["A", {52.1, 13.4}], destinations: ["B"]},
               travel_mode: :drive,
               route_modifiers: [avoid_tolls: true, avoid_highways: false]
             ) == %{
               "origins" => [
                 %{
                   "waypoint" => %{"address" => "A"},
                   "routeModifiers" => %{"avoidTolls" => true}
                 },
                 %{
                   "waypoint" => %{
                     "location" => %{"latLng" => %{"latitude" => 52.1, "longitude" => 13.4}}
                   },
                   "routeModifiers" => %{"avoidTolls" => true}
                 }
               ],
               "destinations" => [%{"waypoint" => %{"address" => "B"}}],
               "travelMode" => "DRIVE"
             }
    end

    for modifiers <- [[avoid_tolls: false], []] do
      test "F5. route_modifiers: #{inspect(modifiers)} adds nothing" do
        request = %{origins: ["A"], destinations: ["B"]}

        assert matrix_body(request, route_modifiers: unquote(modifiers)) ==
                 matrix_body(request, [])
      end
    end
  end

  describe "G. field masks" do
    for {fun, opts, mask} <- [
          {:routes, [fields: ["routes.legs.distanceMeters"]], "routes.legs.distanceMeters"},
          {:routes, [optimize_waypoint_order: true],
           "routes.duration,routes.distanceMeters,routes.polyline.encodedPolyline,routes.optimizedIntermediateWaypointIndex"},
          {:routes, [optimize_waypoint_order: true, fields: ["routes.duration"]],
           "routes.duration,routes.optimizedIntermediateWaypointIndex"},
          {:routes, [optimize_waypoint_order: true, fields: ["routes"]], "routes"},
          {:routes, [optimize_waypoint_order: true, fields: ["*"]], "*"},
          {:routes, [optimize_waypoint_order: true, fields: ["routes.*"]], "routes.*"},
          {:routes,
           [
             optimize_waypoint_order: true,
             fields: ["routes.optimized_intermediate_waypoint_index"]
           ], "routes.optimized_intermediate_waypoint_index"},
          {:routes, [optimize_waypoint_order: false, fields: ["routes.duration"]],
           "routes.duration"},
          {:matrix, [fields: ["duration"]], "duration,originIndex,destinationIndex,status"},
          {:matrix, [fields: ["status", "duration"]],
           "status,duration,originIndex,destinationIndex"},
          {:matrix, [fields: ["*"]], "*"},
          {:matrix, [fields: ["origin_index", "destination_index", "status", "duration"]],
           "origin_index,destination_index,status,duration"}
        ] do
      test "#{fun} #{inspect(opts)}" do
        assert ok!(build(unquote(fun), ok_request(unquote(fun)), unquote(opts))).field_mask ==
                 unquote(mask)
      end
    end

    for fun <- [:routes, :matrix],
        fields <- [
          [],
          "routes.duration",
          ["routes.duration, routes.distanceMeters"],
          ["a b"],
          ["routes.duration\r\nX-Evil: 1"],
          [""],
          [:duration],
          nil
        ] do
      test "#{fun} rejects fields: #{inspect(fields)}" do
        assert details!(
                 build(unquote(fun), secret_request(unquote(fun)), fields: unquote(fields))
               ) == {:invalid_option, :fields}
      end
    end
  end

  describe "H. invalid values" do
    for {fun, opts, details} <- [
          {:routes, [travel_mode: :flying], {:invalid_option, :travel_mode}},
          {:routes, [travel_mode: "DRIVE"], {:invalid_option, :travel_mode}},
          {:routes, [travel_mode: :truck], {:invalid_option, :travel_mode}},
          {:routes, [travel_mode: nil], {:invalid_option, :travel_mode}},
          {:routes, [routing_preference: :fast], {:invalid_option, :routing_preference}},
          {:routes, [intermediates: "Berlin"], {:invalid_option, :intermediates}},
          {:routes, [intermediates: [1]], {:invalid_option, :intermediates}},
          {:routes, [intermediates: [""]], {:invalid_option, :intermediates}},
          {:routes, [intermediates: [:berlin]], {:invalid_option, :intermediates}},
          {:routes, [intermediates: nil], {:invalid_option, :intermediates}},
          {:routes, [intermediates: [{91, 0}]], {:invalid_request, :invalid_coordinates}},
          {:routes, [optimize_waypoint_order: "yes"],
           {:invalid_option, :optimize_waypoint_order}},
          {:routes, [compute_alternative_routes: nil],
           {:invalid_option, :compute_alternative_routes}},
          {:routes, [route_modifiers: [avoid_tolls: "yes"]], {:invalid_option, :route_modifiers}},
          {:routes, [route_modifiers: [avoid_tunnels: true]],
           {:invalid_option, :route_modifiers}},
          {:routes, [route_modifiers: %{avoid_tolls: true}], {:invalid_option, :route_modifiers}},
          {:routes, [route_modifiers: [avoid_tolls: true, avoid_tolls: false]],
           {:invalid_option, :route_modifiers}},
          {:routes, [route_modifiers: [:avoid_tolls]], {:invalid_option, :route_modifiers}},
          {:routes, [departure_time: -1], {:invalid_option, :departure_time}},
          {:routes, [departure_time: "2026-12-11T10:00:00Z"], {:invalid_option, :departure_time}},
          {:routes, [departure_time: ~N[2026-12-11 10:00:00]],
           {:invalid_option, :departure_time}},
          {:routes, [departure_time: 253_402_300_800], {:invalid_option, :departure_time}},
          {:routes, [departure_time: ~U[1969-12-31 23:59:59Z]],
           {:invalid_option, :departure_time}},
          {:routes, [departure_time: :now], {:invalid_option, :departure_time}},
          {:routes, [arrival_time: 1.5], {:invalid_option, :arrival_time}},
          {:routes, [traffic_model: :best], {:invalid_option, :traffic_model}},
          {:routes, [transit_preferences: [allowed_travel_modes: []]],
           {:invalid_option, :transit_preferences}},
          {:routes, [transit_preferences: [allowed_travel_modes: [:tram]]],
           {:invalid_option, :transit_preferences}},
          {:routes, [transit_preferences: [allowed_travel_modes: :bus]],
           {:invalid_option, :transit_preferences}},
          {:routes, [transit_preferences: [routing_preference: :fast]],
           {:invalid_option, :transit_preferences}},
          {:routes, [transit_preferences: [foo: 1]], {:invalid_option, :transit_preferences}},
          {:routes, [units: "metric"], {:invalid_option, :units}},
          {:routes, [language_code: ""], {:invalid_option, :language_code}},
          {:routes, [language_code: :pl], {:invalid_option, :language_code}},
          {:routes, [language_code: <<0xFF>>], {:invalid_option, :language_code}},
          {:routes, [region_code: ""], {:invalid_option, :region_code}},
          {:routes, [units: :metric, units: :imperial], {:invalid_option, :units}},
          {:matrix, [travel_mode: :flying], {:invalid_option, :travel_mode}},
          {:matrix, [units: :si], {:invalid_option, :units}},
          {:matrix, [route_modifiers: [avoid_tolls: "yes"]], {:invalid_option, :route_modifiers}}
        ] do
      test "#{fun} #{inspect(opts)}" do
        assert details!(
                 build(unquote(fun), secret_request(unquote(fun)), unquote(Macro.escape(opts)))
               ) == unquote(details)
      end
    end
  end

  describe "I. unknown options and option-list shape" do
    for {fun, opts} <- [
          {:routes, [foo: 1]},
          {:routes, [timeout: 1_000]},
          {:routes, [max_concurrency: 2]},
          {:routes, [avoid: [:tolls]]},
          {:routes, [mode: :driving]},
          {:routes, [language: "pl"]},
          {:routes, [polyline_quality: :high_quality]},
          {:matrix, [intermediates: []]},
          {:matrix, [optimize_waypoint_order: true]},
          {:matrix, [compute_alternative_routes: true]}
        ] do
      test "#{fun} #{inspect(opts)}" do
        [{key, _value}] = unquote(Macro.escape(opts))

        assert details!(
                 build(unquote(fun), secret_request(unquote(fun)), unquote(Macro.escape(opts)))
               ) == {:unknown_option, key}
      end
    end

    for fun <- [:routes, :matrix], opts <- [[1], [{"units", :metric}], %{units: :metric}] do
      test "#{fun} rejects options #{inspect(opts)}" do
        assert details!(
                 build(unquote(fun), secret_request(unquote(fun)), unquote(Macro.escape(opts)))
               ) == {:invalid_request, :expected_keyword_options}
      end
    end
  end

  describe "J. incompatible options" do
    for {fun, opts, key} <- [
          {:routes, [travel_mode: :walk, routing_preference: :traffic_aware],
           :routing_preference},
          {:routes, [travel_mode: :bicycle, routing_preference: :traffic_aware],
           :routing_preference},
          {:routes, [travel_mode: :transit, routing_preference: :traffic_aware],
           :routing_preference},
          {:matrix, [travel_mode: :walk, routing_preference: :traffic_aware],
           :routing_preference},
          {:routes, [traffic_model: :best_guess], :traffic_model},
          {:routes, [traffic_model: :best_guess, routing_preference: :traffic_aware],
           :traffic_model},
          {:routes,
           [
             traffic_model: :best_guess,
             routing_preference: :traffic_aware_optimal,
             travel_mode: :two_wheeler
           ], :traffic_model},
          {:matrix, [traffic_model: :best_guess], :traffic_model},
          {:routes, [travel_mode: :transit, departure_time: 0, arrival_time: 0], :arrival_time},
          {:matrix, [travel_mode: :transit, departure_time: 0, arrival_time: 0], :arrival_time},
          {:routes, [arrival_time: 0], :arrival_time},
          {:routes, [travel_mode: :drive, arrival_time: 0], :arrival_time},
          {:matrix, [travel_mode: :drive, arrival_time: 0], :arrival_time},
          {:routes,
           [travel_mode: :drive, transit_preferences: [routing_preference: :less_walking]],
           :transit_preferences},
          {:matrix,
           [travel_mode: :drive, transit_preferences: [routing_preference: :less_walking]],
           :transit_preferences},
          {:routes, [travel_mode: :transit, intermediates: ["SECRET_PLACE"]], :intermediates},
          {:routes, [optimize_waypoint_order: true, routing_preference: :traffic_aware_optimal],
           :optimize_waypoint_order},
          {:routes, [compute_alternative_routes: true, intermediates: ["SECRET_PLACE"]],
           :compute_alternative_routes},
          {:routes, [travel_mode: :walk, route_modifiers: [avoid_tolls: true]], :route_modifiers},
          {:routes, [travel_mode: :transit, route_modifiers: [avoid_ferries: true]],
           :route_modifiers},
          {:matrix, [travel_mode: :walk, route_modifiers: [avoid_highways: true]],
           :route_modifiers},
          {:routes, [route_modifiers: [avoid_indoor: true]], :route_modifiers},
          {:routes, [travel_mode: :drive, route_modifiers: [avoid_indoor: true]],
           :route_modifiers},
          {:matrix, [travel_mode: :drive, route_modifiers: [avoid_indoor: true]],
           :route_modifiers}
        ] do
      test "#{fun} #{inspect(opts)}" do
        assert details!(
                 build(unquote(fun), secret_request(unquote(fun)), unquote(Macro.escape(opts)))
               ) == {:incompatible_option, unquote(key)}
      end
    end
  end

  describe "K. limits" do
    test "at most 25 intermediates" do
      ok!(Request.compute_routes(@r, intermediates: ll(25)))
      result = Request.compute_routes(@secret_r, intermediates: ll(26))

      assert details!(result) == {:limit_exceeded, :intermediates}
      assert {:error, %Error{message: "at most 25 intermediates are allowed, got 26"}} = result
    end

    test "at most 625 elements" do
      ok!(matrix(ll(25), ll(25)))
      result = matrix(ll(25), ll(26))

      assert details!(result) == {:limit_exceeded, :elements}

      assert {:error,
              %Error{
                message: "at most 625 elements (origins x destinations) are allowed, got 650"
              }} =
               result
    end

    test "at most 100 elements with transit or traffic_aware_optimal" do
      ok!(matrix(ll(10), ll(10), travel_mode: :transit))

      assert details!(matrix(ll(10), ll(11), travel_mode: :transit)) ==
               {:limit_exceeded, :elements}

      assert details!(matrix(ll(10), ll(11), routing_preference: :traffic_aware_optimal)) ==
               {:limit_exceeded, :elements}

      ok!(matrix(ll(10), ll(11), routing_preference: :traffic_aware))
    end

    test "at most 50 origins and destinations given as an address or place ID" do
      ok!(matrix(addr(25), addr(25)))
      ok!(matrix(addr(49) ++ [%{place_id: "P"}], ll(1)))

      assert details!(matrix(addr(50) ++ [%{place_id: "P"}], ll(1))) ==
               {:limit_exceeded, :address_or_place_id_waypoints}

      assert details!(matrix(addr(49), addr(2))) ==
               {:limit_exceeded, :address_or_place_id_waypoints}
    end
  end

  describe "L. check order" do
    test "unknown options come before the request shape" do
      assert details!(Request.compute_routes(%{}, foo: 1)) == {:unknown_option, :foo}
    end

    test "the request shape comes before option values" do
      assert details!(Request.compute_routes(%{origin: "SECRET_PLACE"}, travel_mode: :flying)) ==
               {:invalid_request, :expected_origin_and_destination}
    end

    test "option values come before compatibility rules" do
      assert details!(
               Request.compute_routes(@secret_r, travel_mode: :walk, routing_preference: :fast)
             ) == {:invalid_option, :routing_preference}
    end

    test "compatibility rules come before limits" do
      assert details!(
               Request.compute_routes(@secret_r, travel_mode: :transit, intermediates: ll(26))
             ) == {:incompatible_option, :intermediates}
    end

    test "unknown options come before duplicates" do
      assert details!(Request.compute_routes(@secret_r, foo: 1, foo: 2)) ==
               {:unknown_option, :foo}
    end
  end

  describe "M. messages" do
    test "unknown option" do
      assert {:error, %Error{message: "unknown option :foo"}} =
               Request.compute_routes(@secret_r, foo: 1)
    end

    test "invalid option" do
      assert {:error, %Error{message: "invalid value for option :units"}} =
               Request.compute_routes(@secret_r, units: :si)
    end

    test "duplicate option" do
      assert {:error, %Error{message: "option :units is given more than once"}} =
               Request.compute_routes(@secret_r, units: :metric, units: :imperial)
    end

    test "R3" do
      assert {:error, %Error{message: "arrival_time cannot be combined with departure_time"}} =
               Request.compute_routes(@secret_r,
                 travel_mode: :transit,
                 departure_time: 0,
                 arrival_time: 0
               )
    end
  end
end
