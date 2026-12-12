defmodule ExMaps.PlacesTest do
  use ExUnit.Case, async: false

  import ExMaps.TestSecrets, only: [without_secret_leak: 1]

  alias ExMaps.{Error, FakeGoogle, Places}
  alias Plug.Conn

  @key "TEST_SECRET_KEY"
  @text_search_path "/v1/places:searchText"
  @place_id "ChIJN1t_tDeuEmsRUsoyG83frY4"
  @photo_name "places/ChIJ/photos/AUc7tX"
  @photo_path "/v1/places/ChIJ/photos/AUc7tX/media"

  setup {FakeGoogle, :setup_places_bypass}

  doctest ExMaps.Places

  defp expect_slow(bypass, sleep_ms) do
    test_pid = self()

    Bypass.expect_once(bypass, "POST", @text_search_path, fn conn ->
      # Cowboy shuts the handler down when the client gives up; let it finish the response.
      Process.flag(:trap_exit, true)
      Process.sleep(sleep_ms)
      send(test_pid, {:slow_response_sent, self()})
      FakeGoogle.json_response(conn, 200, %{})
    end)
  end

  # Bypass 2.1 crashes its instance if a test exits while a handler is still running.
  defp await_slow_handler do
    assert_receive {:slow_response_sent, handler}, 1_000
    ref = Process.monitor(handler)
    assert_receive {:DOWN, ^ref, :process, ^handler, _reason}, 1_000
  end

  test "PW1. text_search POSTs JSON with the key and the default mask in headers", %{
    bypass: bypass
  } do
    body = %{"places" => [%{"id" => @place_id}], "nextPageToken" => "next"}
    FakeGoogle.expect_request(bypass, "POST", @text_search_path, 200, body)

    assert without_secret_leak(fn -> Places.text_search("pizza in Kraków") end) == {:ok, body}

    assert_received {:fake_google_request, conn, raw_body}
    assert Conn.get_req_header(conn, "x-goog-api-key") == [@key]
    assert Conn.get_req_header(conn, "x-goog-fieldmask") == ["places.id,nextPageToken"]
    assert Conn.get_req_header(conn, "content-type") == ["application/json"]
    assert JSON.decode!(raw_body) == %{"textQuery" => "pizza in Kraków"}
    assert conn.query_params == %{}
  end

  test "PW2. an empty JSON object is {:ok, %{}}", %{bypass: bypass} do
    FakeGoogle.expect_request(bypass, "POST", "/v1/places:searchNearby", 200, %{})

    assert without_secret_leak(fn -> Places.nearby_search({50.06, 19.94}, 500) end) == {:ok, %{}}

    assert_received {:fake_google_request, conn, raw_body}

    assert Conn.get_req_header(conn, "x-goog-fieldmask") == [
             "places.id,places.displayName,places.formattedAddress,places.location"
           ]

    assert %{"locationRestriction" => %{"circle" => %{"radius" => 500.0}}} =
             JSON.decode!(raw_body)
  end

  test "PW3. HTTP 403 passes Google's status, message and details through", %{bypass: bypass} do
    FakeGoogle.expect_request(bypass, "POST", @text_search_path, 403, %{
      "error" => %{
        "code" => 403,
        "message" => "x",
        "status" => "PERMISSION_DENIED",
        "details" => [%{"reason" => "R"}]
      }
    })

    assert without_secret_leak(fn -> Places.text_search("pizza") end) ==
             {:error,
              %Error{
                reason: :permission_denied,
                http_status: 403,
                google_status: "PERMISSION_DENIED",
                message: "x",
                details: [%{"reason" => "R"}]
              }}
  end

  test "PW4. HTTP 400 INVALID_ARGUMENT is :bad_request", %{bypass: bypass} do
    FakeGoogle.expect_request(bypass, "POST", @text_search_path, 400, %{
      "error" => %{"code" => 400, "message" => "bad", "status" => "INVALID_ARGUMENT"}
    })

    assert {:error,
            %Error{reason: :bad_request, http_status: 400, google_status: "INVALID_ARGUMENT"}} =
             without_secret_leak(fn -> Places.text_search("pizza") end)
  end

  test "PW5. place_details sends a GET with the query and no body", %{bypass: bypass} do
    body = %{"id" => @place_id, "formattedAddress" => "a"}
    FakeGoogle.expect_request(bypass, "GET", "/v1/places/" <> @place_id, 200, body)

    assert without_secret_leak(fn ->
             Places.place_details(@place_id, language_code: "pl", session_token: "t")
           end) == {:ok, body}

    assert_received {:fake_google_request, conn, ""}
    assert conn.query_params == %{"languageCode" => "pl", "sessionToken" => "t"}
    assert Conn.get_req_header(conn, "content-type") == []
    assert Conn.get_req_header(conn, "x-goog-fieldmask") == ["id,formattedAddress,location"]
    assert Conn.get_req_header(conn, "x-goog-api-key") == [@key]
  end

  test "PW6. autocomplete sends no field mask", %{bypass: bypass} do
    body = %{"suggestions" => []}
    FakeGoogle.expect_request(bypass, "POST", "/v1/places:autocomplete", 200, body)
    token = Places.new_session_token()

    assert without_secret_leak(fn -> Places.autocomplete("Piz", session_token: token) end) ==
             {:ok, body}

    assert_received {:fake_google_request, conn, raw_body}
    assert Conn.get_req_header(conn, "x-goog-fieldmask") == []
    assert JSON.decode!(raw_body) == %{"input" => "Piz", "sessionToken" => token}
  end

  test "PW7. photo_media returns the name and photoUri", %{bypass: bypass} do
    body = %{"name" => @photo_name <> "/media", "photoUri" => "https://example.com/p.jpg"}
    FakeGoogle.expect_request(bypass, "GET", @photo_path, 200, body)

    assert without_secret_leak(fn -> Places.photo_media(@photo_name, max_width_px: 400) end) ==
             {:ok, body}

    assert_received {:fake_google_request, conn, ""}
    assert conn.query_params == %{"maxWidthPx" => "400", "skipHttpRedirect" => "true"}
    assert Conn.get_req_header(conn, "x-goog-fieldmask") == []
  end

  test "PW8. a photo redirect is :unexpected_status and is not followed", %{bypass: bypass} do
    test_pid = self()

    Bypass.expect_once(bypass, "GET", @photo_path, fn conn ->
      send(test_pid, :fake_google_hit)

      conn
      |> Conn.put_resp_header("location", "http://127.0.0.1:#{bypass.port}#{@photo_path}")
      |> Conn.resp(302, "")
    end)

    assert without_secret_leak(fn -> Places.photo_media(@photo_name, max_height_px: 300) end) ==
             {:error,
              %Error{
                reason: :unexpected_status,
                http_status: 302,
                google_status: nil,
                details: nil,
                message: "Google returned HTTP 302"
              }}

    assert_received :fake_google_hit
    refute_received :fake_google_hit
  end

  test "PW9. a 200 body that is not JSON is never embedded", %{bypass: bypass} do
    Bypass.expect_once(bypass, "POST", @text_search_path, fn conn ->
      Conn.resp(conn, 200, "<html>SECRET_PLACE")
    end)

    result = without_secret_leak(fn -> Places.text_search("pizza") end)

    assert result ==
             {:error,
              %Error{
                reason: :invalid_response,
                details: :invalid_json,
                http_status: 200,
                message: "the response body is not valid JSON"
              }}

    refute inspect(result) =~ "SECRET_PLACE"
  end

  test "PW10. invalid input sends no request", %{bypass: bypass} do
    test_pid = self()

    for {method, path} <- [{"POST", @text_search_path}, {"GET", @photo_path}] do
      Bypass.stub(bypass, method, path, fn conn ->
        send(test_pid, :called)
        FakeGoogle.json_response(conn, 200, %{})
      end)
    end

    assert {:error, %Error{reason: :invalid_input, details: {:unknown_option, :key}}} =
             without_secret_leak(fn -> Places.text_search("pizza", key: "other") end)

    assert {:error,
            %Error{reason: :invalid_input, details: {:invalid_request, :expected_photo_size}}} =
             without_secret_leak(fn -> Places.photo_media(@photo_name, timeout: 1_000) end)

    refute_received :called
  end

  test "PW11. a call longer than the timeout option returns :timeout", %{bypass: bypass} do
    expect_slow(bypass, 300)

    assert without_secret_leak(fn -> Places.text_search("pizza", timeout: 100) end) ==
             {:error, %Error{reason: :timeout, message: "no response within 100 ms"}}

    await_slow_handler()
  end
end
