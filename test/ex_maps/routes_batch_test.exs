defmodule ExMaps.RoutesBatchTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog, only: [capture_log: 1, with_log: 1]

  alias ExMaps.{Error, FakeGoogle, Routes}
  alias ExMaps.Routes.Request
  alias Plug.Conn

  @key "TEST_SECRET_KEY"
  @secret "SECRET_PLACE"
  @routes_path "/directions/v2:computeRoutes"

  setup {FakeGoogle, :setup_routes_bypass}
  setup :stub_routes

  defp stub_routes(%{bypass: bypass}) do
    counter = start_supervised!({Agent, fn -> %{requests: 0, in_flight: 0, max_in_flight: 0} end})
    test_pid = self()

    Bypass.stub(bypass, "POST", @routes_path, fn conn ->
      # Cowboy shuts the handler down when the client gives up; let it finish the response.
      Process.flag(:trap_exit, true)
      {:ok, raw_body, conn} = Conn.read_body(conn)
      name = JSON.decode!(raw_body)["origin"]["address"]
      [_label, delay_ms] = String.split(name, "@")
      Agent.update(counter, &request_started/1)
      Process.sleep(String.to_integer(delay_ms))
      Agent.update(counter, &%{&1 | in_flight: &1.in_flight - 1})
      conn = respond(conn, name)
      send(test_pid, {:response_sent, name, self()})
      conn
    end)

    {:ok, counter: counter}
  end

  defp respond(conn, "deny@" <> _delay),
    do:
      FakeGoogle.json_response(conn, 403, %{
        "error" => %{"code" => 403, "status" => "PERMISSION_DENIED", "message" => "denied"}
      })

  defp respond(conn, name),
    do: FakeGoogle.json_response(conn, 200, %{"routes" => [%{"origin" => name}]})

  defp request_started(%{requests: requests, in_flight: in_flight, max_in_flight: max}) do
    %{requests: requests + 1, in_flight: in_flight + 1, max_in_flight: max(max, in_flight + 1)}
  end

  defp requests(counter), do: Agent.get(counter, & &1.requests)
  defp max_in_flight(counter), do: Agent.get(counter, & &1.max_in_flight)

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

  defp batch(requests, opts \\ []),
    do: without_secret_leak(fn -> Routes.compute_routes_batch(requests, opts) end)

  defp request(name), do: %{origin: name, destination: {52.2297, 21.0122}}

  defp origins(results),
    do: Enum.map(results, fn {:ok, %{"routes" => [route]}} -> route["origin"] end)

  test "BA1. results follow input order", %{counter: counter} do
    names = ["a@300", "b@100", "c@200", "d@0"]

    assert names |> Enum.map(&request/1) |> batch() |> origins() == names
    assert requests(counter) == 4
    assert max_in_flight(counter) >= 2
  end

  test "BA2. a failed request affects only its own element" do
    assert [
             {:ok, %{"routes" => [%{"origin" => "a@0"}]}},
             {:error, %Error{reason: :permission_denied, http_status: 403}},
             {:ok, %{"routes" => [%{"origin" => "c@0"}]}}
           ] = ["a@0", "deny@0", "c@0"] |> Enum.map(&request/1) |> batch()
  end

  test "BA3. a builder error is returned as is and its request is not sent", %{counter: counter} do
    assert [{:ok, _first}, builder_error, {:ok, _last}] =
             batch([request("a@0"), %{origin: "SECRET_PLACE"}, request("c@0")])

    assert builder_error == Request.compute_routes(%{origin: "SECRET_PLACE"}, [])
    assert requests(counter) == 2
  end

  test "BA4. :max_concurrency caps the requests in flight", %{counter: counter} do
    names = Enum.map(1..12, &"cap#{&1}@100")

    assert names |> Enum.map(&request/1) |> batch(max_concurrency: 3) |> origins() == names
    assert requests(counter) == 12
    assert max_in_flight(counter) in 2..3
  end

  test "BA5. config :max_concurrency applies when the option is absent", %{counter: counter} do
    put_env(:max_concurrency, 2)
    names = Enum.map(1..6, &"config#{&1}@100")

    assert names |> Enum.map(&request/1) |> batch() |> origins() == names
    assert requests(counter) == 6
    assert max_in_flight(counter) <= 2
  end

  test "BA6. killing the caller stops further requests", %{counter: counter} do
    requests = Enum.map(1..10, &request("cancel#{&1}@500"))

    caller = spawn(fn -> Routes.compute_routes_batch(requests, max_concurrency: 2) end)
    Process.sleep(750)
    Process.exit(caller, :kill)
    Process.sleep(1_500)

    assert requests(counter) <= 4
    assert Task.Supervisor.children(ExMaps.TaskSupervisor) == []
  end

  test "BA7. :timeout bounds each request on its own" do
    assert [
             {:error, %Error{reason: :timeout, message: "no response within 100 ms"}},
             {:ok, %{"routes" => [%{"origin" => "fast@0"}]}}
           ] = batch([request("slow@300"), request("fast@0")], timeout: 100)

    assert_receive {:response_sent, "slow@300", handler}, 1_000
    ref = Process.monitor(handler)
    assert_receive {:DOWN, ^ref, :process, ^handler, _reason}, 1_000
  end

  for {opts, key, message} <- [
        {[timeout: 0], :timeout, "invalid value for option :timeout"},
        {[max_concurrency: 0], :max_concurrency, "invalid value for option :max_concurrency"},
        {[max_concurrency: 1.5], :max_concurrency, "invalid value for option :max_concurrency"},
        {[max_concurrency: 1, max_concurrency: 2], :max_concurrency,
         "option :max_concurrency is given more than once"}
      ] do
    test "BA8. #{inspect(opts)} is an error for every request", %{counter: counter} do
      error =
        {:error,
         %Error{
           reason: :invalid_input,
           details: {:invalid_option, unquote(key)},
           message: unquote(message)
         }}

      assert batch([request("a@0"), %{origin: "A"}], unquote(opts)) == [error, error]
      assert requests(counter) == 0
    end
  end

  test "BA9. an invalid config :max_concurrency is an error for every valid request", %{
    counter: counter
  } do
    put_env(:max_concurrency, 0)

    assert batch([request("a@0")]) == [
             {:error,
              %Error{
                reason: :invalid_config,
                details: {:invalid_config, :max_concurrency},
                message: "config :ex_maps, :max_concurrency must be a positive integer"
              }}
           ]

    assert requests(counter) == 0
  end

  test "BA9. a builder error wins over an invalid config", %{counter: counter} do
    put_env(:max_concurrency, 0)

    assert batch([%{origin: "A"}]) == [Request.compute_routes(%{origin: "A"}, [])]
    assert requests(counter) == 0
  end

  test "BA10. no requests return an empty list and send nothing", %{counter: counter} do
    assert batch([]) == []
    assert batch([], timeout: 0) == []
    assert requests(counter) == 0
  end

  test "BA11. options that are not a keyword list are an error for every request", %{
    counter: counter
  } do
    assert [
             {:error, %Error{details: {:invalid_request, :expected_keyword_options}}},
             {:error, %Error{details: {:invalid_request, :expected_keyword_options}}}
           ] = batch([request("a@0"), request("b@0")], %{timeout: 1})

    assert requests(counter) == 0
  end

  test "BA12. a crash is isolated per request and logs no request values" do
    put_env(:routes_base_url, :invalid)

    log =
      capture_log(fn ->
        assert Routes.compute_routes_batch([request("SECRET_PLACE@0"), request("b@0")]) ==
                 [
                   {:error,
                    %Error{reason: :worker_crashed, message: "the request process crashed"}},
                   {:error,
                    %Error{reason: :worker_crashed, message: "the request process crashed"}}
                 ]
      end)

    assert log =~ "ArgumentError"
    refute log =~ @key
    refute log =~ @secret
    assert Process.alive?(self())
  end

  # A tag hides the map from the compile-time type checker, which would warn on a literal.
  @tag not_a_list: %{origin: "A"}
  test "BA13. requests that are not a list raise FunctionClauseError", %{not_a_list: requests} do
    assert_raise FunctionClauseError, fn -> Routes.compute_routes_batch(requests) end
  end

  test "BA14. compute_routes/2 still rejects :max_concurrency", %{counter: counter} do
    assert {:error, %Error{details: {:unknown_option, :max_concurrency}}} =
             without_secret_leak(fn ->
               Routes.compute_routes(request("a@0"), max_concurrency: 2)
             end)

    assert requests(counter) == 0
  end
end
