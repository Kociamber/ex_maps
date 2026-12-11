defmodule ExMaps.RoutesTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog, only: [capture_log: 1, with_log: 1]

  alias ExMaps.{Error, FakeGoogle, HTTP, Routes}
  alias ExMaps.Routes.Request
  alias Plug.Conn

  @key "TEST_SECRET_KEY"
  @secret "SECRET_PLACE"
  @routes_path "/directions/v2:computeRoutes"
  @matrix_path "/distanceMatrix/v2:computeRouteMatrix"
  @r %{origin: "SECRET_PLACE", destination: {52.2297, 21.0122}}
  @m %{
    origins: ["SECRET_PLACE", {52.1, 13.4}],
    destinations: [%{place_id: "ChIJAZ-GmmbMHkcR_NPqiCq-8HI"}]
  }

  setup {FakeGoogle, :setup_routes_bypass}

  doctest ExMaps.Routes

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
    refute log =~ @secret
    refute inspect(result) =~ @key
    refute inspect(result) =~ @secret
    result
  end

  defp routes(request \\ @r, opts),
    do: without_secret_leak(fn -> Routes.compute_routes(request, opts) end)

  defp matrix(request \\ @m, opts),
    do: without_secret_leak(fn -> Routes.compute_route_matrix(request, opts) end)

  defp expect_slow(bypass, path, sleep_ms) do
    test_pid = self()

    Bypass.expect_once(bypass, "POST", path, fn conn ->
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

  defp stub_no_request(bypass) do
    test_pid = self()

    for path <- [@routes_path, @matrix_path] do
      Bypass.stub(bypass, "POST", path, fn conn ->
        send(test_pid, :called)
        FakeGoogle.json_response(conn, 200, %{})
      end)
    end
  end

  describe "A. request side" do
    test "A1. compute_routes sends the built body, the key and the mask as headers", %{
      bypass: bypass
    } do
      opts = [
        travel_mode: :drive,
        intermediates: ["Skierniewice"],
        route_modifiers: [avoid_tolls: true],
        departure_time: ~U[2026-12-11 10:00:00Z],
        language_code: "pl",
        units: :metric,
        fields: ["routes.duration", "routes.distanceMeters"],
        timeout: 5_000
      ]

      response = %{"routes" => [%{"duration" => "5630s", "distanceMeters" => 137_412}]}
      FakeGoogle.expect_post(bypass, @routes_path, 200, response)

      assert routes(opts) == {:ok, response}

      assert_received {:fake_google_post, conn, raw}
      {:ok, built} = Request.compute_routes(@r, Keyword.delete(opts, :timeout))
      assert conn.method == "POST"
      assert conn.request_path == @routes_path
      assert conn.query_string == ""
      assert Conn.get_req_header(conn, "x-goog-api-key") == [@key]

      assert Conn.get_req_header(conn, "x-goog-fieldmask") == [
               "routes.duration,routes.distanceMeters"
             ]

      assert Conn.get_req_header(conn, "content-type") == ["application/json"]
      assert Jason.decode!(raw) == built.body
      refute raw =~ @key
      refute Map.has_key?(Jason.decode!(raw), "timeout")
    end

    test "A2. compute_route_matrix sends the built body and mask and sorts the result", %{
      bypass: bypass
    } do
      opts = [travel_mode: :drive, route_modifiers: [avoid_tolls: true], fields: ["duration"]]

      FakeGoogle.expect_post(bypass, @matrix_path, 200, [
        %{"originIndex" => 1, "destinationIndex" => 0, "duration" => "10s", "status" => %{}},
        %{"destinationIndex" => 0, "duration" => "5s", "status" => %{}}
      ])

      assert matrix(opts) ==
               {:ok,
                [
                  %{
                    "originIndex" => 0,
                    "destinationIndex" => 0,
                    "duration" => "5s",
                    "status" => %{}
                  },
                  %{
                    "originIndex" => 1,
                    "destinationIndex" => 0,
                    "duration" => "10s",
                    "status" => %{}
                  }
                ]}

      assert_received {:fake_google_post, conn, raw}
      {:ok, built} = Request.compute_route_matrix(@m, opts)
      assert conn.request_path == @matrix_path

      assert Conn.get_req_header(conn, "x-goog-fieldmask") == [
               "duration,originIndex,destinationIndex,status"
             ]

      assert Jason.decode!(raw) == built.body
      assert [%{"routeModifiers" => %{"avoidTolls" => true}} | _] = built.body["origins"]
    end

    test "A3. a charlist key is sent as a string", %{bypass: bypass} do
      put_env(:api_key, String.to_charlist(@key))
      FakeGoogle.expect_post(bypass, @routes_path, 200, %{})

      assert routes([]) == {:ok, %{}}
      assert_received {:fake_google_post, conn, _raw}
      assert Conn.get_req_header(conn, "x-goog-api-key") == [@key]
    end

    test "A4. HTTP.post_json/3 returns only the status and the body", %{bypass: bypass} do
      body = %{"error" => %{"code" => 403, "status" => "PERMISSION_DENIED"}}
      FakeGoogle.expect_post(bypass, @routes_path, 403, body)

      assert HTTP.post_json(@routes_path, %{"a" => "Łódź"}, "routes.duration") ==
               {:ok, 403, Jason.encode!(body)}

      assert_received {:fake_google_post, _conn, raw}
      assert raw == ~s({"a":"Łódź"})
    end
  end

  describe "B. response side" do
    test "B1. an empty routes response means no route", %{bypass: bypass} do
      FakeGoogle.expect_post(bypass, @routes_path, 200, %{})

      assert routes([]) == {:ok, %{}}
    end

    test "B2. a shuffled matrix is sorted with missing indices set to 0", %{bypass: bypass} do
      e1 = %{
        "originIndex" => 1,
        "destinationIndex" => 1,
        "status" => %{},
        "condition" => "ROUTE_EXISTS",
        "distanceMeters" => 5598,
        "duration" => "402s"
      }

      e2 = %{
        "destinationIndex" => 1,
        "status" => %{"code" => 5, "message" => "Not found"},
        "condition" => "ROUTE_MATRIX_ELEMENT_CONDITION_UNSPECIFIED"
      }

      e3 = %{"originIndex" => 1, "status" => %{}, "condition" => "ROUTE_NOT_FOUND"}

      e4 = %{
        "status" => %{},
        "condition" => "ROUTE_EXISTS",
        "distanceMeters" => 822,
        "duration" => "160s"
      }

      FakeGoogle.expect_post(bypass, @matrix_path, 200, [e1, e2, e3, e4])

      assert matrix([]) ==
               {:ok,
                [
                  Map.merge(e4, %{"originIndex" => 0, "destinationIndex" => 0}),
                  Map.put(e2, "originIndex", 0),
                  Map.put(e3, "destinationIndex", 0),
                  e1
                ]}
    end

    @error_info %{
      "@type" => "type.googleapis.com/google.rpc.ErrorInfo",
      "reason" => "API_KEY_INVALID",
      "domain" => "googleapis.com"
    }

    for {fun, path, status, body, expected} <- [
          {:routes, @routes_path, 403,
           %{
             "error" => %{
               "code" => 403,
               "message" => "The request is missing a valid API key.",
               "status" => "PERMISSION_DENIED"
             }
           },
           %Error{
             reason: :permission_denied,
             http_status: 403,
             google_status: "PERMISSION_DENIED",
             message: "The request is missing a valid API key.",
             details: []
           }},
          {:routes, @routes_path, 400,
           %{
             "error" => %{
               "code" => 400,
               "message" => "API key not valid. Please pass a valid API key.",
               "status" => "INVALID_ARGUMENT",
               "details" => [@error_info]
             }
           },
           %Error{
             reason: :bad_request,
             http_status: 400,
             google_status: "INVALID_ARGUMENT",
             message: "API key not valid. Please pass a valid API key.",
             details: [@error_info]
           }},
          {:matrix, @matrix_path, 400,
           [
             %{
               "error" => %{
                 "code" => 400,
                 "message" => "Origin and destination must be set.",
                 "status" => "INVALID_ARGUMENT"
               }
             }
           ],
           %Error{
             reason: :bad_request,
             http_status: 400,
             google_status: "INVALID_ARGUMENT",
             message: "Origin and destination must be set.",
             details: []
           }},
          {:matrix, @matrix_path, 429,
           %{
             "error" => %{
               "code" => 429,
               "message" => "Quota exceeded.",
               "status" => "RESOURCE_EXHAUSTED"
             }
           },
           %Error{
             reason: :rate_limited,
             http_status: 429,
             google_status: "RESOURCE_EXHAUSTED",
             message: "Quota exceeded.",
             details: []
           }}
        ] do
      test "B3. #{fun}: HTTP #{status} is #{inspect(expected.reason)}", %{bypass: bypass} do
        FakeGoogle.expect_post(
          bypass,
          unquote(path),
          unquote(status),
          unquote(Macro.escape(body))
        )

        assert unquote(fun)([]) == {:error, unquote(Macro.escape(expected))}
      end
    end

    test "B3. an HTML 503 is a server error with the fallback message", %{bypass: bypass} do
      Bypass.expect_once(bypass, "POST", @routes_path, fn conn ->
        Conn.resp(conn, 503, "<html>Service Unavailable</html>")
      end)

      assert routes([]) ==
               {:error,
                %Error{
                  reason: :server_error,
                  http_status: 503,
                  google_status: nil,
                  details: nil,
                  message: "Google returned HTTP 503"
                }}
    end

    test "B3. a 302 redirect is not followed", %{bypass: bypass} do
      Bypass.expect_once(bypass, "POST", @routes_path, fn conn ->
        conn
        |> Conn.put_resp_header("location", "http://127.0.0.1:#{bypass.port}/elsewhere")
        |> Conn.resp(302, "")
      end)

      assert routes([]) ==
               {:error,
                %Error{
                  reason: :unexpected_status,
                  http_status: 302,
                  google_status: nil,
                  details: nil,
                  message: "Google returned HTTP 302"
                }}
    end

    for {fun, path} <- [routes: @routes_path, matrix: @matrix_path] do
      test "B4. #{fun}: a 200 body that is not JSON is never embedded", %{bypass: bypass} do
        Bypass.expect_once(bypass, "POST", unquote(path), fn conn ->
          Conn.resp(conn, 200, "<html>SECRET_PLACE")
        end)

        assert unquote(fun)([]) ==
                 {:error,
                  %Error{
                    reason: :invalid_response,
                    details: :invalid_json,
                    http_status: 200,
                    message: "the response body is not valid JSON"
                  }}
      end
    end

    test "B5. a refused connection is a transport error", %{bypass: bypass} do
      Bypass.down(bypass)

      assert routes([]) ==
               {:error,
                %Error{
                  reason: :transport,
                  details: {:transport, :econnrefused},
                  message: "transport error: :econnrefused"
                }}
    end

    test "B6. a call longer than the timeout option returns :timeout", %{bypass: bypass} do
      expect_slow(bypass, @routes_path, 300)

      assert routes(timeout: 100) ==
               {:error, %Error{reason: :timeout, message: "no response within 100 ms"}}

      await_slow_handler()
    end

    test "B7. config :timeout bounds a call without the option", %{bypass: bypass} do
      put_env(:timeout, 100)
      expect_slow(bypass, @routes_path, 300)

      assert routes([]) ==
               {:error, %Error{reason: :timeout, message: "no response within 100 ms"}}

      await_slow_handler()
    end

    test "B7. the timeout option wins over config :timeout", %{bypass: bypass} do
      put_env(:timeout, 50)
      expect_slow(bypass, @routes_path, 200)

      assert routes(timeout: 1_000) == {:ok, %{}}
      await_slow_handler()
    end

    test "B8. no answer within :recv_timeout is a transport timeout", %{bypass: bypass} do
      put_env(:recv_timeout, 100)
      expect_slow(bypass, @routes_path, 300)

      assert routes([]) ==
               {:error,
                %Error{
                  reason: :transport,
                  details: {:transport, :timeout},
                  message: "transport error: :timeout"
                }}

      await_slow_handler()
    end
  end

  describe "C. no request sent" do
    for key <- [nil, "", ~c""] do
      test "C1. api_key #{inspect(key)} is :missing_api_key", %{bypass: bypass} do
        put_env(:api_key, unquote(key))
        stub_no_request(bypass)

        assert routes([]) ==
                 {:error,
                  %Error{
                    reason: :missing_api_key,
                    message: "config :ex_maps, :api_key is missing or empty"
                  }}

        refute_received :called
      end
    end

    test "C1. matrix with api_key nil is :missing_api_key", %{bypass: bypass} do
      put_env(:api_key, nil)
      stub_no_request(bypass)

      assert {:error, %Error{reason: :missing_api_key}} = matrix([])
      refute_received :called
    end

    for key <- [{@key}, %{key: @key}] do
      test "C1. api_key #{inspect(key)} is :invalid_config", %{bypass: bypass} do
        put_env(:api_key, unquote(Macro.escape(key)))
        stub_no_request(bypass)

        result = routes([])

        assert result ==
                 {:error,
                  %Error{
                    reason: :invalid_config,
                    details: {:invalid_config, :api_key},
                    message: "config :ex_maps, :api_key must be a string or a charlist"
                  }}

        refute inspect(result) =~ @key
        refute_received :called
      end
    end

    for value <- [0, -1, 1.5, :infinity, nil, "1000"] do
      test "C2. timeout: #{inspect(value)} is invalid", %{bypass: bypass} do
        stub_no_request(bypass)

        assert routes(timeout: unquote(value)) ==
                 {:error,
                  %Error{
                    reason: :invalid_input,
                    details: {:invalid_option, :timeout},
                    message: "invalid value for option :timeout"
                  }}

        refute_received :called
      end
    end

    test "C2. matrix timeout: 0 is invalid", %{bypass: bypass} do
      stub_no_request(bypass)

      assert matrix(timeout: 0) ==
               {:error,
                %Error{
                  reason: :invalid_input,
                  details: {:invalid_option, :timeout},
                  message: "invalid value for option :timeout"
                }}

      refute_received :called
    end

    test "C2. a duplicate timeout is invalid", %{bypass: bypass} do
      stub_no_request(bypass)

      assert routes(timeout: 1_000, timeout: 2_000) ==
               {:error,
                %Error{
                  reason: :invalid_input,
                  details: {:invalid_option, :timeout},
                  message: "option :timeout is given more than once"
                }}

      refute_received :called
    end

    for value <- [0, :infinity] do
      test "C3. config :timeout #{inspect(value)} is :invalid_config", %{bypass: bypass} do
        put_env(:timeout, unquote(value))
        stub_no_request(bypass)

        assert routes([]) ==
                 {:error,
                  %Error{
                    reason: :invalid_config,
                    details: {:invalid_config, :timeout},
                    message: "config :ex_maps, :timeout must be a positive integer"
                  }}

        refute_received :called
      end
    end

    test "C4. builder errors are returned unchanged", %{bypass: bypass} do
      stub_no_request(bypass)

      assert routes(%{origin: "SECRET_PLACE"}, []) ==
               Request.compute_routes(%{origin: "SECRET_PLACE"}, [])

      assert {:error, %Error{details: {:unknown_option, :max_concurrency}}} =
               routes(max_concurrency: 2)

      assert {:error, %Error{details: {:invalid_request, :expected_keyword_options}}} =
               routes(%{timeout: 1})

      assert {:error, %Error{details: {:unknown_option, :intermediates}}} =
               matrix(intermediates: [])

      refute_received :called
    end

    test "C5. the timeout option is checked before the builder, config after it", %{
      bypass: bypass
    } do
      stub_no_request(bypass)

      assert {:error, %Error{details: {:invalid_option, :timeout}}} =
               routes(%{origin: "A"}, timeout: 0)

      assert {:error, %Error{details: {:invalid_option, :timeout}}} =
               routes(foo: 1, timeout: 1, timeout: 2)

      put_env(:timeout, 0)

      assert {:error, %Error{details: {:invalid_request, :expected_origin_and_destination}}} =
               routes(%{origin: "A"}, [])

      refute_received :called
    end

    test "C6. config :max_concurrency does not affect single calls", %{bypass: bypass} do
      put_env(:max_concurrency, 0)
      FakeGoogle.expect_post(bypass, @routes_path, 200, %{})

      assert routes([]) == {:ok, %{}}
    end
  end

  test "D. a crash in the request process is isolated and logs no request values" do
    put_env(:routes_base_url, :invalid)

    log =
      capture_log(fn ->
        assert Routes.compute_routes(@r, []) ==
                 {:error, %Error{reason: :worker_crashed, message: "the request process crashed"}}
      end)

    assert log =~ "ArgumentError"
    refute log =~ @key
    refute log =~ @secret
    assert Process.alive?(self())
  end

  test "E. Routes shares the :ex_maps pool with the legacy client", %{bypass: bypass} do
    assert [_pool] =
             for(
               {:ex_maps, _pid, :worker, [:hackney_pool]} = child <-
                 Supervisor.which_children(ExMaps.Supervisor),
               do: child
             )

    {:ok, bypass: legacy} = FakeGoogle.setup_bypass(%{})
    put_env(:connect_timeout, 200)
    previous_max_connections = :hackney_pool.max_connections(:ex_maps)
    :hackney_pool.set_max_connections(:ex_maps, 1)
    on_exit(fn -> :hackney_pool.set_max_connections(:ex_maps, previous_max_connections) end)
    test_pid = self()

    Bypass.expect_once(legacy, "GET", "/maps/api/directions/json", fn conn ->
      send(test_pid, {:legacy_request_started, self()})
      Process.sleep(1_000)
      FakeGoogle.json_response(conn, 200, %{"status" => "OK"})
    end)

    stub_no_request(bypass)
    legacy_call = Task.async(fn -> ExMaps.get_directions([%{origin: "A", destination: "B"}]) end)
    assert_receive {:legacy_request_started, legacy_handler}, 1_000

    assert routes([]) ==
             {:error,
              %Error{
                reason: :transport,
                details: {:transport, :checkout_timeout},
                message: "transport error: :checkout_timeout"
              }}

    assert Task.await(legacy_call, 2_000) == [%{"status" => "OK"}]
    ref = Process.monitor(legacy_handler)
    assert_receive {:DOWN, ^ref, :process, ^legacy_handler, _reason}, 1_000
    refute_received :called
  end
end
