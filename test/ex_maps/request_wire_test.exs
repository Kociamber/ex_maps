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

    assert ExMaps.Cache.count_all() == 0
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
