defmodule ExMaps.ApiTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]

  alias ExMaps.{Error, FakeGoogle, FinchHelpers, HTTP}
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

  test "HTTP 200 with JSON returns {:ok, decoded map}", %{bypass: bypass} do
    FakeGoogle.expect_json(bypass, 200, %{"status" => "OK", "routes" => [%{"summary" => "A1"}]})

    assert get_directions() == [{:ok, %{"status" => "OK", "routes" => [%{"summary" => "A1"}]}}]
  end

  test "HTTP 200 with invalid JSON returns an :invalid_json error", %{bypass: bypass} do
    Bypass.expect_once(bypass, fn conn -> Conn.resp(conn, 200, "<DirectionsResponse/>") end)

    assert get_directions() == [
             {:error,
              %Error{
                reason: :invalid_response,
                details: :invalid_json,
                message: "the response body is not valid JSON",
                http_status: 200
              }}
           ]
  end

  test "HTTP 200 with body status ZERO_RESULTS returns {:ok, map}", %{bypass: bypass} do
    body = %{"status" => "ZERO_RESULTS", "routes" => []}
    FakeGoogle.expect_json(bypass, 200, body)

    assert get_directions() == [{:ok, body}]
  end

  for {status, reason} <- [
        {"REQUEST_DENIED", :permission_denied},
        {"OVER_QUERY_LIMIT", :rate_limited}
      ] do
    test "HTTP 200 with body status #{status} returns a #{inspect(reason)} error", %{
      bypass: bypass
    } do
      FakeGoogle.expect_json(bypass, 200, %{"status" => unquote(status), "routes" => []})

      assert get_directions() == [
               {:error,
                %Error{
                  reason: unquote(reason),
                  details: [],
                  message: "Google returned status #{unquote(status)}",
                  http_status: 200,
                  google_status: unquote(status)
                }}
             ]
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
           end) == [{:ok, body}]
  end

  for {status, reason} <- [
        {400, :bad_request},
        {401, :unauthenticated},
        {403, :permission_denied},
        {404, :not_found},
        {418, :unexpected_status},
        {429, :rate_limited},
        {500, :server_error},
        {503, :server_error},
        {302, :unexpected_status}
      ] do
    test "HTTP #{status} returns a #{inspect(reason)} error", %{bypass: bypass} do
      FakeGoogle.expect_json(bypass, unquote(status), @error_body)

      assert get_directions() == [
               {:error,
                %Error{
                  reason: unquote(reason),
                  details: [],
                  message: "denied",
                  http_status: unquote(status),
                  google_status: "REQUEST_DENIED"
                }}
             ]
    end
  end

  test "a 302 redirect is not followed", %{bypass: bypass} do
    Bypass.expect_once(bypass, fn conn ->
      conn
      |> Conn.put_resp_header("location", "http://127.0.0.1:#{bypass.port}/elsewhere")
      |> Conn.resp(302, "")
    end)

    assert get_directions() == [
             {:error,
              %Error{
                reason: :unexpected_status,
                message: "Google returned HTTP 302",
                http_status: 302
              }}
           ]
  end

  test "a refused connection returns a :transport error", %{bypass: bypass} do
    Bypass.down(bypass)

    assert [{:error, %Error{reason: :transport, details: {:transport, :econnrefused}}}] =
             get_directions()
  end

  test "a response slower than :recv_timeout returns a :transport timeout", %{bypass: bypass} do
    put_env(:recv_timeout, 100)
    test_pid = self()

    Bypass.expect_once(bypass, fn conn ->
      # Cowboy shuts the handler down when the client gives up; let it finish the response.
      Process.flag(:trap_exit, true)
      Process.sleep(300)
      send(test_pid, :slow_response_sent)
      FakeGoogle.json_response(conn, 200, %{"status" => "OK"})
    end)

    assert [{:error, %Error{reason: :transport, details: {:transport, :timeout}}}] =
             get_directions()

    assert_receive :slow_response_sent, 1_000
  end

  for {key, reason, details} <- [
        {nil, :missing_api_key, nil},
        {"", :missing_api_key, nil},
        {~c"", :missing_api_key, nil},
        {{@key}, :invalid_config, {:invalid_config, :api_key}},
        {%{key: @key}, :invalid_config, {:invalid_config, :api_key}}
      ] do
    test "api_key #{inspect(key)} returns a #{inspect(reason)} error without a request", %{
      bypass: bypass
    } do
      put_env(:api_key, unquote(Macro.escape(key)))
      test_pid = self()

      Bypass.stub(bypass, "GET", "/maps/api/directions/json", fn conn ->
        send(test_pid, :called)
        FakeGoogle.json_response(conn, 200, %{"status" => "OK"})
      end)

      assert [
               {:error,
                %Error{
                  reason: unquote(reason),
                  details: unquote(Macro.escape(details)),
                  http_status: nil,
                  google_status: nil
                }}
             ] = get_directions()

      refute_received :called
    end
  end

  test "a charlist api_key is sent as the key parameter", %{bypass: bypass} do
    put_env(:api_key, String.to_charlist(@key))
    FakeGoogle.expect_json(bypass, 200, %{"status" => "OK"})

    assert get_directions() == [{:ok, %{"status" => "OK"}}]
    assert_received {:fake_google_request, conn}
    assert conn.query_string == "origin=A&destination=B&key=#{@key}"
  end

  test "HTTP.get/2 appends the key and returns only the status and body", %{bypass: bypass} do
    FakeGoogle.expect_json(bypass, 403, @error_body)

    assert HTTP.get("/maps/api/directions/json", [{"origin", "A B"}]) ==
             {:ok, 403, Jason.encode!(@error_body)}

    assert_received {:fake_google_request, conn}
    assert conn.query_string == "origin=A%20B&key=#{@key}"
  end

  defp requests(counter, path), do: Agent.get(counter, &Map.get(&1, path, 0))

  defp stub_counted(bypass, counter, method, path, respond) do
    test_pid = self()

    Bypass.stub(bypass, method, path, fn conn ->
      Agent.update(counter, &Map.update(&1, path, 1, fn count -> count + 1 end))
      send(test_pid, {:accept_encoding, Conn.get_req_header(conn, "accept-encoding")})
      respond.(conn)
    end)
  end

  defp put_req_default_options(options) do
    previous = Application.fetch_env(:req, :default_options)
    Application.put_env(:req, :default_options, options)

    on_exit(fn ->
      case previous do
        {:ok, previous_value} -> Application.put_env(:req, :default_options, previous_value)
        :error -> Application.delete_env(:req, :default_options)
      end
    end)
  end

  test "the ExMaps.Finch pool is supervised" do
    assert {ExMaps.Finch, pid, _type, _modules} =
             List.keyfind(Supervisor.which_children(ExMaps.Supervisor), ExMaps.Finch, 0)

    assert is_pid(pid)
  end

  test "the Finch pool defaults to 50 connections, a 15 s idle time and a 5 s connect timeout" do
    assert ExMaps.Application.finch_options() == [
             name: ExMaps.Finch,
             pools: %{
               default: [
                 size: 50,
                 count: 1,
                 conn_max_idle_time: 15_000,
                 conn_opts: [transport_opts: [timeout: 5_000]]
               ]
             }
           ]
  end

  test "config :max_connections and :connect_timeout configure the Finch pool" do
    put_env(:max_connections, 7)
    put_env(:connect_timeout, 1_234)

    assert [name: ExMaps.Finch, pools: %{default: pool}] = ExMaps.Application.finch_options()
    assert pool[:size] == 7
    assert pool[:conn_opts] == [transport_opts: [timeout: 1_234]]

    start_supervised!(
      {Finch, Keyword.put(ExMaps.Application.finch_options(), :name, :ex_maps_finch_options_test)}
    )
  end

  test "more requests in flight than the pool allows wait :connect_timeout, then fail", %{
    bypass: bypass
  } do
    FinchHelpers.restart_finch(max_connections: 1)
    put_env(:connect_timeout, 200)

    Bypass.stub(bypass, "GET", "/maps/api/directions/json", fn conn ->
      Process.sleep(1_000)
      FakeGoogle.json_response(conn, 200, %{"status" => "OK"})
    end)

    results =
      without_secret_leak(fn ->
        ExMaps.get_directions([@directions, @directions], max_concurrency: 2)
      end)

    assert {:ok, %{"status" => "OK"}} in results

    assert Enum.any?(
             results,
             &match?(
               {:error, %Error{reason: :transport, details: {:transport, :checkout_timeout}}},
               &1
             )
           )
  end

  for status <- [503, 429] do
    test "HTTP #{status} is not retried", %{bypass: bypass} do
      counter = start_supervised!({Agent, fn -> %{} end})

      stub_counted(bypass, counter, "GET", "/maps/api/directions/json", fn conn ->
        FakeGoogle.json_response(conn, unquote(status), @error_body)
      end)

      assert [{:error, %Error{http_status: unquote(status)}}] = get_directions()
      assert requests(counter, "/maps/api/directions/json") == 1
    end
  end

  test "config :req, :default_options does not change requests", %{bypass: bypass} do
    put_req_default_options(
      retry: :transient,
      redirect: true,
      decode_body: true,
      http_errors: :raise,
      compressed: true
    )

    {:ok, bypass: routes} = FakeGoogle.setup_routes_bypass(%{})
    counter = start_supervised!({Agent, fn -> %{} end})

    stub_counted(bypass, counter, "GET", "/maps/api/directions/json", fn conn ->
      FakeGoogle.json_response(conn, 503, @error_body)
    end)

    stub_counted(bypass, counter, "GET", "/maps/api/distancematrix/json", fn conn ->
      conn
      |> Conn.put_resp_header("location", "http://127.0.0.1:#{bypass.port}/elsewhere")
      |> Conn.resp(302, "")
    end)

    stub_counted(bypass, counter, "GET", "/elsewhere", fn conn ->
      FakeGoogle.json_response(conn, 200, %{"status" => "OK"})
    end)

    stub_counted(routes, counter, "POST", "/directions/v2:computeRoutes", fn conn ->
      FakeGoogle.json_response(conn, 403, %{
        "error" => %{"code" => 403, "status" => "PERMISSION_DENIED", "message" => "denied"}
      })
    end)

    assert [{:error, %Error{reason: :server_error, http_status: 503}}] = get_directions()

    assert [{:error, %Error{reason: :unexpected_status, http_status: 302}}] =
             without_secret_leak(fn ->
               ExMaps.get_distance_matrix([%{origins: ["A"], destinations: ["B"]}])
             end)

    assert {:error, %ExMaps.Error{reason: :permission_denied, http_status: 403}} =
             without_secret_leak(fn ->
               ExMaps.Routes.compute_routes(%{origin: "A", destination: "B"}, [])
             end)

    assert requests(counter, "/maps/api/directions/json") == 1
    assert requests(counter, "/maps/api/distancematrix/json") == 1
    assert requests(counter, "/elsewhere") == 0
    assert requests(counter, "/directions/v2:computeRoutes") == 1

    for _request <- 1..3, do: assert_received({:accept_encoding, []})
  end

  test "requests do not ask for a compressed response", %{bypass: bypass} do
    FakeGoogle.expect_json(bypass, 200, %{"status" => "OK"})

    assert get_directions() == [{:ok, %{"status" => "OK"}}]
    assert_received {:fake_google_request, conn}
    assert Conn.get_req_header(conn, "accept-encoding") == []
  end
end
