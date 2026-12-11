defmodule ExMaps.TimeZoneTest do
  use ExUnit.Case, async: false

  import ExMaps.TestSecrets, only: [without_secret_leak: 1]

  alias ExMaps.{Error, FakeGoogle, TimeZone}
  alias Plug.Conn

  @key "TEST_SECRET_KEY"
  @path "/maps/api/timezone/json"
  @location {39.603481, -119.682251}

  setup {FakeGoogle, :setup_bypass}

  doctest ExMaps.TimeZone

  test "TW1. time_zone sends a GET with the key in the query and returns the body", %{
    bypass: bypass
  } do
    ok = %{
      "status" => "OK",
      "dstOffset" => 0,
      "rawOffset" => -28_800,
      "timeZoneId" => "America/Los_Angeles",
      "timeZoneName" => "Pacific Standard Time"
    }

    FakeGoogle.expect_json(bypass, 200, ok)

    assert without_secret_leak(fn ->
             TimeZone.time_zone(@location, timestamp: 1_331_161_200, language: "en")
           end) == {:ok, ok}

    assert_received {:fake_google_request, conn}
    assert conn.method == "GET"
    assert conn.request_path == @path

    assert conn.query_params == %{
             "location" => "39.603481,-119.682251",
             "timestamp" => "1331161200",
             "language" => "en",
             "key" => @key
           }

    assert Conn.get_req_header(conn, "x-goog-api-key") == []
  end

  test "TW2. REQUEST_DENIED passes errorMessage through as message", %{bypass: bypass} do
    FakeGoogle.expect_json(bypass, 200, %{"status" => "REQUEST_DENIED", "errorMessage" => "m"})

    assert without_secret_leak(fn -> TimeZone.time_zone(@location) end) ==
             {:error,
              %Error{
                reason: :permission_denied,
                http_status: 200,
                google_status: "REQUEST_DENIED",
                message: "m",
                details: []
              }}
  end

  test "TW3. ZERO_RESULTS is {:ok, map}", %{bypass: bypass} do
    body = %{"status" => "ZERO_RESULTS"}
    FakeGoogle.expect_json(bypass, 200, body)

    assert without_secret_leak(fn -> TimeZone.time_zone({0, -140}, timeout: 1_000) end) ==
             {:ok, body}
  end
end
