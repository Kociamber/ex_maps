defmodule ExMaps.ElevationTest do
  use ExUnit.Case, async: false

  import ExMaps.TestSecrets, only: [without_secret_leak: 1]

  alias ExMaps.{Elevation, Error, FakeGoogle}
  alias Plug.Conn

  @key "TEST_SECRET_KEY"
  @path "/maps/api/elevation/json"

  setup {FakeGoogle, :setup_bypass}

  doctest ExMaps.Elevation

  test "EW1. elevation sends a GET with the key in the query and returns the body", %{
    bypass: bypass
  } do
    ok = %{"status" => "OK", "results" => [%{"elevation" => 1608.6}]}
    FakeGoogle.expect_json(bypass, 200, ok)

    assert without_secret_leak(fn -> Elevation.elevation([{39.7391536, -104.9847034}]) end) ==
             {:ok, ok}

    assert_received {:fake_google_request, conn}
    assert conn.method == "GET"
    assert conn.request_path == @path
    assert conn.query_params == %{"locations" => "39.7391536,-104.9847034", "key" => @key}
    assert Conn.get_req_header(conn, "x-goog-api-key") == []
  end

  test "EW2. DATA_NOT_AVAILABLE is {:ok, map}", %{bypass: bypass} do
    body = %{"status" => "DATA_NOT_AVAILABLE", "results" => []}
    FakeGoogle.expect_json(bypass, 200, body)

    assert without_secret_leak(fn ->
             Elevation.elevation_along_path([{0, 0}, {0, 1}], 2, timeout: 1_000)
           end) == {:ok, body}
  end

  test "EW3. INVALID_REQUEST is :bad_request with google_status", %{bypass: bypass} do
    FakeGoogle.expect_json(bypass, 200, %{
      "status" => "INVALID_REQUEST",
      "error_message" => "m",
      "results" => []
    })

    assert without_secret_leak(fn -> Elevation.elevation({:polyline, "gfo}EtohhU"}) end) ==
             {:error,
              %Error{
                reason: :bad_request,
                http_status: 200,
                google_status: "INVALID_REQUEST",
                message: "m",
                details: []
              }}
  end
end
