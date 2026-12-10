defmodule ExMaps.ApiTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]

  alias ExMaps.{Api, FakeGoogle, HTTP}
  alias Plug.Conn

  @key "TEST_SECRET_KEY"
  @directions %{origin: "A", destination: "B"}
  @error_body %{"status" => "REQUEST_DENIED", "error_message" => "denied"}

  setup {FakeGoogle, :setup_bypass}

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

  defp without_secret_leak(fun) do
    {result, log} = with_log(fun)
    refute log =~ @key
    refute inspect(result) =~ @key
    result
  end

  defp get_directions, do: without_secret_leak(fn -> ExMaps.get_directions([@directions]) end)

  test "HTTP 200 with JSON returns the decoded map", %{bypass: bypass} do
    FakeGoogle.expect_json(bypass, 200, %{"status" => "OK", "routes" => [%{"summary" => "A1"}]})

    assert get_directions() == [%{"status" => "OK", "routes" => [%{"summary" => "A1"}]}]
  end

  test "HTTP 200 with invalid JSON returns {:error, %Jason.DecodeError{}}", %{bypass: bypass} do
    Bypass.expect_once(bypass, fn conn -> Conn.resp(conn, 200, "<DirectionsResponse/>") end)

    assert [{:error, %Jason.DecodeError{}}] = get_directions()
  end

  for status <- ["REQUEST_DENIED", "OVER_QUERY_LIMIT", "ZERO_RESULTS"] do
    test "HTTP 200 with body status #{status} returns the map unchanged", %{bypass: bypass} do
      body = %{"status" => unquote(status), "routes" => []}
      FakeGoogle.expect_json(bypass, 200, body)

      assert get_directions() == [body]
    end
  end

  test "a matrix with a partial ZERO_RESULTS element is returned unchanged", %{bypass: bypass} do
    body = %{
      "status" => "OK",
      "origin_addresses" => ["A"],
      "destination_addresses" => ["B", "C"],
      "rows" => [
        %{
          "elements" => [
            %{
              "status" => "OK",
              "distance" => %{"value" => 1520},
              "duration" => %{"value" => 301}
            },
            %{"status" => "ZERO_RESULTS"}
          ]
        }
      ]
    }

    FakeGoogle.expect_json(bypass, 200, body)

    assert without_secret_leak(fn ->
             ExMaps.get_distance_matrix([%{origins: ["A"], destinations: ["B", "C"]}])
           end) == [body]
  end

  for {status, reason} <- [
        {400, :bad_request},
        {401, :api_key_invalid},
        {403, :forbidden},
        {404, :not_found},
        {418, {:unexpected_status, 418}},
        {429, :too_many_requests},
        {500, :server_error},
        {503, :server_error},
        {302, {:unexpected_status, 302}}
      ] do
    test "HTTP #{status} returns {:error, #{inspect(reason)}, body}", %{bypass: bypass} do
      FakeGoogle.expect_json(bypass, unquote(status), @error_body)

      assert get_directions() == [
               {:error, unquote(Macro.escape(reason)), Jason.encode!(@error_body)}
             ]
    end
  end

  test "a 302 redirect is not followed", %{bypass: bypass} do
    Bypass.expect_once(bypass, fn conn ->
      conn
      |> Conn.put_resp_header("location", "http://127.0.0.1:#{bypass.port}/elsewhere")
      |> Conn.resp(302, "")
    end)

    assert get_directions() == [{:error, {:unexpected_status, 302}, ""}]
  end

  test "a refused connection returns {:error, :econnrefused}", %{bypass: bypass} do
    Bypass.down(bypass)

    assert get_directions() == [{:error, :econnrefused}]
  end

  test "a response slower than :recv_timeout returns {:error, :timeout}", %{bypass: bypass} do
    put_env(:recv_timeout, 100)
    test_pid = self()

    Bypass.expect_once(bypass, fn conn ->
      # Cowboy shuts the handler down when the client gives up; let it finish the response.
      Process.flag(:trap_exit, true)
      Process.sleep(300)
      send(test_pid, :slow_response_sent)
      FakeGoogle.json_response(conn, 200, %{"status" => "OK"})
    end)

    assert get_directions() == [{:error, :timeout}]
    assert_receive :slow_response_sent, 1_000
  end

  for key <- [nil, ""] do
    test "api_key #{inspect(key)} returns {:error, :missing_api_key} without a request", %{
      bypass: bypass
    } do
      put_env(:api_key, unquote(key))
      test_pid = self()

      Bypass.stub(bypass, "GET", "/maps/api/directions/json", fn conn ->
        send(test_pid, :called)
        FakeGoogle.json_response(conn, 200, %{"status" => "OK"})
      end)

      assert get_directions() == [{:error, :missing_api_key}]
      refute_received :called
    end
  end

  test "HTTP.get/2 appends the key and returns only the status and body", %{bypass: bypass} do
    FakeGoogle.expect_json(bypass, 403, @error_body)

    assert HTTP.get("/maps/api/directions/json", [{"origin", "A B"}]) ==
             {:ok, 403, Jason.encode!(@error_body)}

    assert_received {:fake_google_request, conn}
    assert conn.query_string == "origin=A%20B&key=#{@key}"
  end

  test "Api.send_and_parse_request/2 builds, sends and classifies the request", %{
    bypass: bypass
  } do
    FakeGoogle.expect_json(bypass, 429, @error_body)

    assert Api.send_and_parse_request(@directions, []) ==
             {:error, :too_many_requests, Jason.encode!(@error_body)}

    assert Api.send_and_parse_request(@directions, output_format: :xml) ==
             {:error, :unsupported_output_format}
  end

  test "the :ex_maps hackney pool is supervised with 50 connections" do
    assert {:ex_maps, pid, :worker, [:hackney_pool]} =
             List.keyfind(Supervisor.which_children(ExMaps.Supervisor), :ex_maps, 0)

    assert is_pid(pid)
    assert :hackney_pool.max_connections(:ex_maps) == 50
  end
end
