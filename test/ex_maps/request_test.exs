defmodule ExMaps.RequestTest do
  use ExUnit.Case, async: true

  alias ExMaps.Request

  doctest Request

  defp params!(service, coordinates, options) do
    {:ok, %{params: params}} = Request.build(service, coordinates, options)
    params
  end

  defp directions_query(origin, options \\ []) do
    :directions
    |> params!(%{origin: origin, destination: "Warszawa Centralna"}, options)
    |> URI.encode_query(:rfc3986)
  end

  defp origin_param(origin) do
    with {:ok, %{params: params}} <-
           Request.build(:directions, %{origin: origin, destination: "B"}, []) do
      {:ok, :proplists.get_value("origin", params)}
    end
  end

  defp option_params(options) do
    with {:ok, %{params: params}} <-
           Request.build(:directions, %{origin: "A", destination: "B"}, options) do
      {:ok, Enum.drop(params, 2)}
    end
  end

  test "1: reserved and non-ASCII characters are percent-encoded" do
    assert directions_query("Park & Ride, Łódź") ==
             "origin=Park%20%26%20Ride%2C%20%C5%81%C3%B3d%C5%BA&destination=Warszawa%20Centralna"
  end

  test "2: plus and hash signs are encoded" do
    assert directions_query("Plac+Wolności") =~ "%2B"
    assert directions_query("Ulica 5 #2") =~ "%23"
  end

  for {input, expected} <- [
        {{52, 21}, {:ok, "52,21"}},
        {{52.2297, 21.0122}, {:ok, "52.2297,21.0122"}},
        {{1.0e-5, -1.0e-7}, {:ok, "0.00001,-0.0000001"}},
        {{52.0, -1.0e-9}, {:ok, "52,0"}},
        {{91, 0}, {:error, {:invalid_request, :invalid_coordinates}}},
        {{0, -180.5}, {:error, {:invalid_request, :invalid_coordinates}}}
      ] do
    test "3: coordinates #{inspect(input)}" do
      assert origin_param(unquote(Macro.escape(input))) == unquote(Macro.escape(expected))
    end
  end

  test "4: place ids get the place_id: prefix" do
    assert origin_param(%{place_id: "X"}) == {:ok, "place_id:X"}
  end

  for {name, options} <- [
        {"first element",
         [waypoints: [{:optimize, true}, "Berlin", {52.1, 13.4}, %{place_id: "PID"}]]},
        {"last element",
         [waypoints: ["Berlin", {52.1, 13.4}, %{place_id: "PID"}, {:optimize, true}]]},
        {"top-level option",
         [waypoints: ["Berlin", {52.1, 13.4}, %{place_id: "PID"}], optimize_waypoints: true]}
      ] do
    test "5: waypoints are optimized with the #{name} form" do
      assert option_params(unquote(Macro.escape(options))) ==
               {:ok, [{"waypoints", "optimize:true|Berlin|52.1,13.4|place_id:PID"}]}
    end
  end

  test "5: waypoints without optimize have no prefix" do
    assert option_params(waypoints: ["Berlin", {52.1, 13.4}, %{place_id: "PID"}]) ==
             {:ok, [{"waypoints", "Berlin|52.1,13.4|place_id:PID"}]}

    assert option_params(waypoints: [{:optimize, false}, "Berlin"], optimize_waypoints: false) ==
             {:ok, [{"waypoints", "Berlin"}]}
  end

  test "6: alternatives is sent only when true" do
    assert option_params(alternatives: true) == {:ok, [{"alternatives", "true"}]}
    assert option_params(alternatives: false) == {:ok, []}
  end

  test "7: departure and arrival times" do
    departure = ~U[2026-12-10 08:00:00Z]
    unix = Integer.to_string(DateTime.to_unix(departure))

    assert option_params(departure_time: :now) == {:ok, [{"departure_time", "now"}]}
    assert option_params(departure_time: departure) == {:ok, [{"departure_time", unix}]}
    assert option_params(arrival_time: departure) == {:ok, [{"arrival_time", unix}]}
    assert option_params(arrival_time: 1_700_000_000) == {:ok, [{"arrival_time", "1700000000"}]}
    assert option_params(arrival_time: :now) == {:error, {:invalid_option, :arrival_time}}
    assert option_params(departure_time: -1) == {:error, {:invalid_option, :departure_time}}
  end

  for {options, expected} <- [
        {[mode: :flying], {:error, {:invalid_option, :mode}}},
        {[units: "metric"], {:error, {:invalid_option, :units}}},
        {[avoid: [:tolls, :stairs]], {:error, {:invalid_option, :avoid}}},
        {[waypoints: "Berlin"], {:error, {:invalid_option, :waypoints}}},
        {[waypoints: [{:optimize, :yes}, "Berlin"]], {:error, {:invalid_option, :waypoints}}},
        {[waypoints: [{91, 0}]], {:error, {:invalid_request, :invalid_coordinates}}},
        {[optimize_waypoints: "yes"], {:error, {:invalid_option, :optimize_waypoints}}},
        {[language: :pl], {:error, {:invalid_option, :language}}},
        {[language: ""], {:error, {:invalid_option, :language}}},
        {[region: ""], {:error, {:invalid_option, :region}}},
        {[language: "pl", region: "de"], {:ok, [{"language", "pl"}, {"region", "de"}]}},
        {[foo: 1], {:error, {:unknown_option, :foo}}},
        {[protocol: :http, ttl: 1_000], {:error, {:unknown_option, :ttl}}},
        {[protocol: :http], {:ok, []}},
        {[output_format: :json, max_concurrency: 2, timeout: 1], {:ok, []}},
        {[1], {:error, {:invalid_request, :expected_keyword_options}}},
        {[travel_mode: :drive], {:error, {:unknown_option, :travel_mode}}},
        {[foo: 1, output_format: :xml], {:error, {:unknown_option, :foo}}},
        {[mode: :walking, avoid: [:tolls, :indoor]],
         {:ok, [{"mode", "walking"}, {"avoid", "tolls|indoor"}]}}
      ] do
    test "8: options #{inspect(options)}" do
      assert option_params(unquote(Macro.escape(options))) == unquote(Macro.escape(expected))
    end
  end

  test "8: the item shape is checked before unknown options" do
    assert Request.build(:directions, %{origins: ["A"], destinations: ["B"]}, foo: 1) ==
             {:error, {:invalid_request, :expected_origin_and_destination}}
  end

  test "9: XML output is unsupported, JSON is accepted" do
    coordinates = %{origin: "A", destination: "B"}

    assert Request.build(:directions, coordinates, output_format: :xml) ==
             {:error, :unsupported_output_format}

    assert {:ok, %{path: "/maps/api/directions/json"}} =
             Request.build(:directions, coordinates, output_format: :json)
  end

  for {service, coordinates, reason} <- [
        {:directions, %{origins: ["A"], destinations: ["B"]}, :expected_origin_and_destination},
        {:directions, %{origin: "A"}, :expected_origin_and_destination},
        {:directions, %{origin: ["A"], destination: "B"}, :expected_origin_and_destination},
        {:directions, [origin: "A", destination: "B"], :expected_origin_and_destination},
        {:distance_matrix, %{origin: "A", destination: "B"}, :expected_origins_and_destinations},
        {:distance_matrix, %{origins: "A", destinations: ["B"]},
         :expected_origins_and_destinations},
        {:distance_matrix, %{origins: [], destinations: ["B"]},
         :expected_origins_and_destinations},
        {:distance_matrix, %{origins: ["A"], destinations: [1]},
         :expected_origins_and_destinations}
      ] do
    test "10: #{service} rejects #{inspect(coordinates)}" do
      assert Request.build(unquote(service), unquote(Macro.escape(coordinates)), []) ==
               {:error, {:invalid_request, unquote(reason)}}
    end
  end

  test "10: distance matrix joins origins and destinations" do
    assert Request.build(
             :distance_matrix,
             %{origins: ["A", {52, 21}], destinations: [%{place_id: "P"}]},
             []
           ) ==
             {:ok,
              %{
                path: "/maps/api/distancematrix/json",
                params: [{"origins", "A|52,21"}, {"destinations", "place_id:P"}]
              }}
  end

  test "11: option order does not change the params" do
    coordinates = %{origin: "A", destination: "B"}

    assert params!(:directions, coordinates, units: :metric, language: "pl") ==
             params!(:directions, coordinates, language: "pl", units: :metric)
  end
end
