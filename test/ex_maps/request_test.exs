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
        {[foo: 1], {:ok, []}},
        {[protocol: :http, ttl: 1_000], {:ok, []}},
        {[mode: :walking, avoid: [:tolls, :indoor]],
         {:ok, [{"mode", "walking"}, {"avoid", "tolls|indoor"}]}}
      ] do
    test "8: options #{inspect(options)}" do
      assert option_params(unquote(Macro.escape(options))) == unquote(Macro.escape(expected))
    end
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

defmodule ExMaps.RequestWireTest do
  use ExUnit.Case, async: false

  alias ExMaps.{FakeGoogle, RequestString}

  setup {FakeGoogle, :setup_bypass}

  for {name, origin, sent} <- [
        {"1: reserved and non-ASCII characters", "Park & Ride, Łódź", "Park & Ride, Łódź"},
        {"2: plus sign", "Plac+Wolności", "Plac+Wolności"},
        {"2: hash sign", "Ulica 5 #2", "Ulica 5 #2"},
        {"3: integer coordinates", {52, 21}, "52,21"},
        {"3: float coordinates", {52.2297, 21.0122}, "52.2297,21.0122"},
        {"3: tiny coordinates", {1.0e-5, -1.0e-7}, "0.00001,-0.0000001"}
      ] do
    test "#{name} arrive at Google unchanged", %{bypass: bypass} do
      FakeGoogle.expect_json(bypass, 200, %{"status" => "OK"})

      assert ExMaps.get_directions([
               %{origin: unquote(Macro.escape(origin)), destination: "Warszawa Centralna"}
             ]) == [%{"status" => "OK"}]

      assert_received {:fake_google_request, conn}

      assert conn.query_params == %{
               "origin" => unquote(sent),
               "destination" => "Warszawa Centralna",
               "key" => "TEST_SECRET_KEY"
             }
    end
  end

  test "get_distance_matrix/2 always calls the distance matrix endpoint", %{bypass: bypass} do
    FakeGoogle.expect_json(bypass, 200, %{"status" => "OK"})

    assert ExMaps.get_distance_matrix([%{origins: ["A", "B"], destinations: ["C"]}]) == [
             %{"status" => "OK"}
           ]

    assert_received {:fake_google_request, conn}
    assert conn.request_path == "/maps/api/distancematrix/json"
    assert conn.query_params["origins"] == "A|B"
  end

  test "invalid items become error elements without a request or a cache entry", %{
    bypass: bypass
  } do
    FakeGoogle.expect_json(bypass, 200, %{"status" => "OK"})

    assert ExMaps.get_directions([
             %{origins: ["A"], destinations: ["B"]},
             %{origin: "A", destination: "B"},
             %{origin: {91, 0}, destination: "B"}
           ]) == [
             {:error, {:invalid_request, :expected_origin_and_destination}},
             %{"status" => "OK"},
             {:error, {:invalid_request, :invalid_coordinates}}
           ]

    assert ExMaps.get_distance_matrix([%{origin: "A", destination: "B"}], mode: :flying) == [
             {:error, {:invalid_request, :expected_origins_and_destinations}}
           ]

    assert ExMaps.get_directions([%{origin: "A", destination: "B"}], output_format: :xml) == [
             {:error, :unsupported_output_format}
           ]

    assert ExMaps.Cache.get({%{origin: "A", destination: "B"}, [output_format: :xml]}) == nil
    assert_received {:fake_google_request, _conn}
    refute_received {:fake_google_request, _conn}
  end

  test "9: RequestString.build/2 ignores the protocol option and always uses HTTPS" do
    Application.put_env(:ex_maps, :legacy_base_url, nil)

    url = RequestString.build(%{origin: "A", destination: "B"}, protocol: :http)

    assert String.starts_with?(url, "https://")

    assert String.ends_with?(
             url,
             "/maps/api/directions/json?origin=A&destination=B&key=TEST_SECRET_KEY"
           )
  end

  test "RequestString.build/2 encodes, honours legacy_base_url and raises on invalid input", %{
    bypass: bypass
  } do
    assert RequestString.build(%{origins: ["A B"], destinations: ["C|D"]}, units: :metric) ==
             "http://127.0.0.1:#{bypass.port}/maps/api/distancematrix/json" <>
               "?origins=A%20B&destinations=C%7CD&units=metric&key=TEST_SECRET_KEY"

    assert_raise ArgumentError, fn ->
      RequestString.build(%{origin: "A", destination: "B"}, output_format: :xml)
    end
  end
end
