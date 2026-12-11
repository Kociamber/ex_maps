defmodule ExMaps.RequestWireTest do
  use ExUnit.Case, async: false

  alias ExMaps.{Error, FakeGoogle}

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
             ]) == [{:ok, %{"status" => "OK"}}]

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
             {:ok, %{"status" => "OK"}}
           ]

    assert_received {:fake_google_request, conn}
    assert conn.request_path == "/maps/api/distancematrix/json"
    assert conn.query_params["origins"] == "A|B"
  end

  test "invalid items become error elements without a request", %{bypass: bypass} do
    FakeGoogle.expect_json(bypass, 200, %{"status" => "OK"})

    assert ExMaps.get_directions([
             %{origins: ["A"], destinations: ["B"]},
             %{origin: "A", destination: "B"},
             %{origin: {91, 0}, destination: "B"}
           ]) == [
             invalid_input(
               {:invalid_request, :expected_origin_and_destination},
               "expected %{origin: waypoint, destination: waypoint}"
             ),
             {:ok, %{"status" => "OK"}},
             invalid_input(
               {:invalid_request, :invalid_coordinates},
               "latitude must be within -90..90 and longitude within -180..180"
             )
           ]

    assert ExMaps.get_distance_matrix([%{origin: "A", destination: "B"}], mode: :flying) == [
             invalid_input(
               {:invalid_request, :expected_origins_and_destinations},
               "expected %{origins: [waypoint, ...], destinations: [waypoint, ...]}"
             )
           ]

    assert ExMaps.get_directions([%{origin: "A", destination: "B"}], output_format: :xml) == [
             {:error,
              %Error{
                reason: :invalid_input,
                details: {:invalid_option, :output_format},
                message: "output_format :xml is not supported"
              }}
           ]

    assert_received {:fake_google_request, _conn}
    refute_received {:fake_google_request, _conn}
  end

  test "unknown options become error elements without a request", %{bypass: bypass} do
    test_pid = self()

    Bypass.stub(bypass, "GET", "/maps/api/directions/json", fn conn ->
      send(test_pid, :called)
      FakeGoogle.json_response(conn, 200, %{"status" => "OK"})
    end)

    item = %{origin: "A", destination: "B"}

    assert ExMaps.get_directions([item, item], ttl: 1) == [
             invalid_input({:unknown_option, :ttl}, "unknown option :ttl"),
             invalid_input({:unknown_option, :ttl}, "unknown option :ttl")
           ]

    refute_received :called
  end

  test "execution options are checked before unknown options" do
    assert ExMaps.get_directions([%{origin: "A", destination: "B"}], timeout: 0, foo: 1) == [
             invalid_input({:invalid_option, :timeout}, "invalid value for option :timeout")
           ]
  end

  defp invalid_input(details, message),
    do: {:error, %Error{reason: :invalid_input, details: details, message: message}}
end
