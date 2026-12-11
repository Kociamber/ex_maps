defmodule ExMaps.HTTPTest do
  use ExUnit.Case, async: false

  alias ExMaps.{FakeGoogle, HTTP}
  alias Plug.Conn

  @key "TEST_SECRET_KEY"

  setup {FakeGoogle, :setup_places_bypass}

  defp put_env(key, value) do
    previous = Application.fetch_env(:ex_maps, key)
    Application.put_env(:ex_maps, key, value)

    on_exit(fn ->
      case previous do
        {:ok, previous_value} -> Application.put_env(:ex_maps, key, previous_value)
        :error -> Application.delete_env(:ex_maps, key)
      end
    end)
  end

  test "H1. a GET sends the key and field mask headers, the query and no body", %{
    bypass: bypass
  } do
    FakeGoogle.expect_request(bypass, "GET", "/v1/places/abc", 200, %{"id" => "abc"})

    assert HTTP.request(:places, :get, "/v1/places/abc",
             query: [{"languageCode", "pl"}],
             field_mask: "id"
           ) == {:ok, 200, ~s({"id":"abc"})}

    assert_received {:fake_google_request, conn, raw_body}
    assert conn.method == "GET"
    assert conn.request_path == "/v1/places/abc"
    assert Conn.get_req_header(conn, "x-goog-api-key") == [@key]
    assert Conn.get_req_header(conn, "x-goog-fieldmask") == ["id"]
    assert conn.query_params == %{"languageCode" => "pl"}
    assert Conn.get_req_header(conn, "content-type") == []
    assert raw_body == ""
  end

  test "H2. a POST with a body and no field mask sends JSON and no field mask header", %{
    bypass: bypass
  } do
    FakeGoogle.expect_request(bypass, "POST", "/v1/places:autocomplete", 200, %{})

    assert {:ok, 200, "{}"} =
             HTTP.request(:places, :post, "/v1/places:autocomplete",
               body: %{"input" => "Łódź"},
               field_mask: nil
             )

    assert_received {:fake_google_request, conn, raw_body}
    assert Conn.get_req_header(conn, "x-goog-fieldmask") == []
    assert Conn.get_req_header(conn, "content-type") == ["application/json"]
    assert Conn.get_req_header(conn, "x-goog-api-key") == [@key]
    assert raw_body == ~s({"input":"Łódź"})
  end

  test "H3. base_url/1 falls back to the three Google hosts" do
    for key <- [:legacy_base_url, :routes_base_url, :places_base_url], do: put_env(key, nil)

    assert HTTP.base_url(:maps) == "https://maps.googleapis.com"
    assert HTTP.base_url(:routes) == "https://routes.googleapis.com"
    assert HTTP.base_url(:places) == "https://places.googleapis.com"
  end

  test "H4. :places_base_url is used for places and :routes_base_url does not affect it", %{
    bypass: bypass
  } do
    put_env(:routes_base_url, "http://127.0.0.1:2")
    FakeGoogle.expect_request(bypass, "GET", "/v1/places/abc", 200, %{})

    assert HTTP.base_url(:places) == "http://127.0.0.1:#{bypass.port}"
    assert {:ok, 200, "{}"} = HTTP.request(:places, :get, "/v1/places/abc", [])
    assert_received {:fake_google_request, _conn, _raw_body}
  end

  test "H5. a missing key returns :missing_api_key and sends nothing" do
    put_env(:api_key, nil)

    assert HTTP.request(:places, :get, "/v1/places/abc", field_mask: "id") ==
             {:error, :missing_api_key}

    refute_received {:fake_google_request, _conn, _raw_body}
  end

  test "H6. a key that is not a string or charlist is an invalid config" do
    put_env(:api_key, 123)

    assert HTTP.request(:places, :get, "/v1/places/abc", []) ==
             {:error, {:invalid_config, :api_key}}
  end

  test "H7. a redirect is returned, not followed", %{bypass: bypass} do
    test_pid = self()

    Bypass.expect_once(bypass, "GET", "/v1/places/abc", fn conn ->
      send(test_pid, :fake_google_hit)

      conn
      |> Conn.put_resp_header("location", "http://127.0.0.1:#{bypass.port}/v1/places/abc")
      |> Conn.resp(302, "")
    end)

    assert {:ok, 302, _body} = HTTP.request(:places, :get, "/v1/places/abc", [])
    assert_received :fake_google_hit
    refute_received :fake_google_hit
  end

  test "H8. the query is RFC 3986 encoded and never carries the key", %{bypass: bypass} do
    FakeGoogle.expect_request(bypass, "GET", "/v1/places/abc", 200, %{})

    assert {:ok, 200, "{}"} =
             HTTP.request(:places, :get, "/v1/places/abc", query: [{"q", "a b&c"}])

    assert_received {:fake_google_request, conn, _raw_body}
    assert conn.query_string == "q=a%20b%26c"
    refute conn.query_string =~ "key="
  end
end
