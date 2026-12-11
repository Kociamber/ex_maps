defmodule ExMaps.SmokeTest do
  use ExUnit.Case, async: false

  alias ExMaps.FakeGoogle

  setup {FakeGoogle, :setup_bypass}

  test "get_directions/1 calls the directions endpoint and returns the decoded body", %{
    bypass: bypass
  } do
    FakeGoogle.expect_json(bypass, 200, %{"status" => "OK", "routes" => []})

    assert ExMaps.get_directions([%{origin: "A", destination: "B"}]) == [
             {:ok, %{"status" => "OK", "routes" => []}}
           ]

    assert_received {:fake_google_request, conn}
    assert conn.request_path == "/maps/api/directions/json"
    assert conn.query_params["key"] == "TEST_SECRET_KEY"
  end
end
