defmodule ExMaps.GeocodingTest do
  use ExUnit.Case, async: false

  import ExMaps.TestSecrets, only: [without_secret_leak: 1]

  alias ExMaps.{Error, FakeGoogle, Geocoding}
  alias Plug.Conn

  @key "TEST_SECRET_KEY"
  @path "/maps/api/geocode/json"
  @ok %{"status" => "OK", "results" => [%{"place_id" => "ChIJd8BlQ2BZwokRAFUEcm_qrcA"}]}

  setup {FakeGoogle, :setup_bypass}

  doctest ExMaps.Geocoding

  defp geocode(address, opts),
    do: without_secret_leak(fn -> Geocoding.geocode(address, opts) end)

  defp expect_slow(bypass, sleep_ms) do
    test_pid = self()

    Bypass.expect_once(bypass, "GET", @path, fn conn ->
      # Cowboy shuts the handler down when the client gives up; let it finish the response.
      Process.flag(:trap_exit, true)
      Process.sleep(sleep_ms)
      send(test_pid, {:slow_response_sent, self()})
      FakeGoogle.json_response(conn, 200, @ok)
    end)
  end

  # Bypass 2.1 crashes its instance if a test exits while a handler is still running.
  defp await_slow_handler do
    assert_receive {:slow_response_sent, handler}, 1_000
    ref = Process.monitor(handler)
    assert_receive {:DOWN, ^ref, :process, ^handler, _reason}, 1_000
  end

  test "GW1. geocode sends a GET with the key in the query and returns the body", %{
    bypass: bypass
  } do
    FakeGoogle.expect_json(bypass, 200, @ok)

    assert geocode("Warszawa", components: [country: "PL"]) == {:ok, @ok}

    assert_received {:fake_google_request, conn}
    assert conn.method == "GET"
    assert conn.request_path == @path

    assert conn.query_params == %{
             "address" => "Warszawa",
             "components" => "country:PL",
             "key" => @key
           }

    assert Conn.get_req_header(conn, "x-goog-api-key") == []
  end

  test "GW2. ZERO_RESULTS is {:ok, map}", %{bypass: bypass} do
    FakeGoogle.expect_json(bypass, 200, %{"status" => "ZERO_RESULTS", "results" => []})

    assert geocode("Warszawa", []) == {:ok, %{"status" => "ZERO_RESULTS", "results" => []}}
  end

  test "GW3. REQUEST_DENIED is :permission_denied with Google's message", %{bypass: bypass} do
    FakeGoogle.expect_json(bypass, 200, %{
      "status" => "REQUEST_DENIED",
      "error_message" => "m",
      "results" => []
    })

    assert geocode("Warszawa", []) ==
             {:error,
              %Error{
                reason: :permission_denied,
                http_status: 200,
                google_status: "REQUEST_DENIED",
                message: "m",
                details: []
              }}
  end

  test "GW4. OVER_QUERY_LIMIT is :rate_limited", %{bypass: bypass} do
    FakeGoogle.expect_json(bypass, 200, %{"status" => "OVER_QUERY_LIMIT", "results" => []})

    assert {:error, %Error{reason: :rate_limited, google_status: "OVER_QUERY_LIMIT"}} =
             geocode("Warszawa", [])
  end

  test "GW5. invalid input sends no request", %{bypass: bypass} do
    test_pid = self()

    Bypass.stub(bypass, "GET", @path, fn conn ->
      send(test_pid, :called)
      FakeGoogle.json_response(conn, 200, @ok)
    end)

    assert {:error, %Error{reason: :invalid_input, details: {:unknown_option, :key}}} =
             geocode("Warszawa", key: "other")

    refute_received :called
  end

  test "GW6. a call longer than the timeout option returns :timeout", %{bypass: bypass} do
    expect_slow(bypass, 300)

    assert geocode("Warszawa", timeout: 100) ==
             {:error, %Error{reason: :timeout, message: "no response within 100 ms"}}

    await_slow_handler()
  end

  test "GW7. reverse_geocode sends latlng", %{bypass: bypass} do
    FakeGoogle.expect_json(bypass, 200, @ok)

    assert without_secret_leak(fn ->
             Geocoding.reverse_geocode({52.2297, 21.0122}, language: "pl")
           end) == {:ok, @ok}

    assert_received {:fake_google_request, conn}
    assert conn.request_path == @path

    assert conn.query_params == %{
             "latlng" => "52.2297,21.0122",
             "language" => "pl",
             "key" => @key
           }
  end

  test "GW8. geocode_place sends place_id", %{bypass: bypass} do
    FakeGoogle.expect_json(bypass, 200, @ok)

    assert without_secret_leak(fn -> Geocoding.geocode_place("ChIJd8BlQ2BZwokRAFUEcm_qrcA") end) ==
             {:ok, @ok}

    assert_received {:fake_google_request, conn}
    assert conn.request_path == @path
    assert conn.query_params == %{"place_id" => "ChIJd8BlQ2BZwokRAFUEcm_qrcA", "key" => @key}
  end
end
