defmodule ExMaps.ExecutorTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog, only: [capture_log: 1]

  alias ExMaps.{Error, Execution, Executor, FakeGoogle}

  doctest Executor

  setup :start_counter
  setup {FakeGoogle, :setup_bypass}

  defp start_counter(_context) do
    {:ok, counter} = Agent.start(fn -> %{requests: 0, in_flight: 0, max_in_flight: 0} end)
    on_exit(fn -> Agent.stop(counter) end)
    {:ok, counter: counter}
  end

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

  defp item(name, delay_ms \\ 0), do: %{origin: "#{name}@#{delay_ms}", destination: "B"}

  defp stub_google(bypass, counter, status \\ 200) do
    test_pid = self()

    for path <- ["/maps/api/directions/json", "/maps/api/distancematrix/json"] do
      Bypass.stub(bypass, "GET", path, fn conn ->
        # Cowboy shuts the handler down when the client gives up; let it finish the response.
        Process.flag(:trap_exit, true)
        origin = conn.query_params["origin"] || conn.query_params["origins"]
        [_name, delay_ms] = String.split(origin, "@")
        Agent.update(counter, &request_started/1)
        Process.sleep(String.to_integer(delay_ms))
        Agent.update(counter, &%{&1 | in_flight: &1.in_flight - 1})
        conn = FakeGoogle.json_response(conn, status, %{"status" => "OK", "origin" => origin})
        send(test_pid, {:response_sent, origin})
        conn
      end)
    end
  end

  defp request_started(%{requests: requests, in_flight: in_flight, max_in_flight: max}) do
    %{requests: requests + 1, in_flight: in_flight + 1, max_in_flight: max(max, in_flight + 1)}
  end

  defp requests(counter), do: Agent.get(counter, & &1.requests)
  defp max_in_flight(counter), do: Agent.get(counter, & &1.max_in_flight)

  defp origins(results), do: Enum.map(results, &elem(&1, 1)["origin"])

  test "(a) a fast call does not wait behind a slow one", %{bypass: bypass, counter: counter} do
    stub_google(bypass, counter)

    slow = Task.async(fn -> ExMaps.get_directions([item("slow", 1_000)]) end)
    Process.sleep(50)
    {elapsed_us, fast} = :timer.tc(fn -> ExMaps.get_directions([item("fast")]) end)

    assert origins(fast) == ["fast@0"]
    assert elapsed_us < 700_000
    assert origins(Task.await(slow)) == ["slow@1000"]
  end

  test "(b) a crashing item becomes a :worker_crashed error and nothing else is affected", %{
    bypass: bypass,
    counter: counter
  } do
    stub_google(bypass, counter)
    other_caller = Task.async(fn -> ExMaps.get_directions([item("other", 300)]) end)

    capture_log(fn ->
      assert Execution.run(
               [1, :boom, 3],
               fn
                 :boom -> raise "x"
                 i -> {:ok, i}
               end,
               10,
               15_000
             ) == [
               {:ok, 1},
               {:error, %Error{reason: :worker_crashed, message: "the request process crashed"}},
               {:ok, 3}
             ]
    end)

    assert origins(Task.await(other_caller)) == ["other@300"]
  end

  test "(c) results follow input order", %{bypass: bypass, counter: counter} do
    stub_google(bypass, counter)
    items = Enum.map([500, 100, 300, 0, 200], &item("order#{&1}", &1))

    assert items |> ExMaps.get_directions() |> origins() == Enum.map(items, & &1.origin)
    assert max_in_flight(counter) >= 2
  end

  test "(d) an item slower than :timeout returns a :timeout error without an exit", %{
    bypass: bypass,
    counter: counter
  } do
    Process.flag(:trap_exit, true)
    stub_google(bypass, counter)

    {elapsed_us, result} =
      :timer.tc(fn -> ExMaps.get_directions([item("late", 1_500)], timeout: 200) end)

    assert result == [
             {:error, %Error{reason: :timeout, message: "no response within 200 ms"}}
           ]

    assert elapsed_us < 900_000
    refute_receive {:EXIT, _pid, _reason}, 100
    assert Process.alive?(self())
    assert_receive {:response_sent, "late@1500"}, 2_000
  end

  test "(e) killing the caller stops further requests", %{bypass: bypass, counter: counter} do
    stub_google(bypass, counter)
    items = Enum.map(1..10, &item("cancel#{&1}", 500))

    caller = spawn(fn -> ExMaps.get_directions(items, max_concurrency: 2) end)
    Process.sleep(750)
    Process.exit(caller, :kill)
    Process.sleep(1_500)

    assert requests(counter) in 1..4
    assert Task.Supervisor.children(ExMaps.TaskSupervisor) == []
  end

  test "(f) :max_concurrency caps the requests in flight", %{bypass: bypass, counter: counter} do
    stub_google(bypass, counter)
    items = Enum.map(1..20, &item("cap#{&1}", 100))

    assert items |> ExMaps.get_directions(max_concurrency: 3) |> origins() ==
             Enum.map(items, & &1.origin)

    assert requests(counter) == 20
    assert max_in_flight(counter) in 2..3
  end

  test "config :ex_maps, :max_concurrency applies when the option is absent", %{
    bypass: bypass,
    counter: counter
  } do
    put_env(:max_concurrency, 1)
    stub_google(bypass, counter)
    items = Enum.map(1..4, &item("config#{&1}", 50))

    assert items |> ExMaps.get_directions() |> origins() == Enum.map(items, & &1.origin)
    assert max_in_flight(counter) == 1
  end

  for key <- [:max_concurrency, :timeout], value <- [0, -1, 1.5, :infinity, "10", nil] do
    test "#{key}: #{inspect(value)} returns an :invalid_input error per item",
         %{bypass: bypass, counter: counter} do
      stub_google(bypass, counter)
      options = [{unquote(key), unquote(Macro.escape(value))}]

      error =
        {:error,
         %Error{
           reason: :invalid_input,
           details: {:invalid_option, unquote(key)},
           message: "invalid value for option #{inspect(unquote(key))}"
         }}

      assert ExMaps.get_directions([item("a"), item("b")], options) == [error, error]

      assert ExMaps.get_distance_matrix([%{origins: ["a@0"], destinations: ["b"]}], options) ==
               [error]

      assert requests(counter) == 0
    end
  end

  test "an invalid configured value returns an :invalid_config error per item", %{
    bypass: bypass,
    counter: counter
  } do
    put_env(:timeout, :infinity)
    stub_google(bypass, counter)

    assert ExMaps.get_directions([item("a")]) == [
             {:error,
              %Error{
                reason: :invalid_config,
                details: {:invalid_config, :timeout},
                message: "config :ex_maps, :timeout must be a positive integer"
              }}
           ]

    assert requests(counter) == 0
  end

  test "(g) no shim modules or compatibility functions; only the task and Finch children" do
    for module <- [
          ExMaps.DirectionsCoordinator,
          ExMaps.DistanceMatrixCoordinator,
          ExMaps.MainCoordinator,
          ExMaps.RequestString
        ] do
      refute Code.ensure_loaded?(module)
    end

    assert Code.ensure_loaded?(ExMaps.Api) and Code.ensure_loaded?(ExMaps.Worker)
    refute function_exported?(ExMaps.Api, :send_and_parse_request, 2)
    refute function_exported?(ExMaps.Worker, :get_results, 2)

    child_ids =
      for {id, _pid, _type, _modules} <- Supervisor.which_children(ExMaps.Supervisor), do: id

    assert MapSet.new(child_ids) == MapSet.new([ExMaps.TaskSupervisor, ExMaps.Finch])
  end

  test "(h) a burst of 403 responses leaves :ex_maps running", %{
    bypass: bypass,
    counter: counter
  } do
    stub_google(bypass, counter, 403)

    for i <- 1..50 do
      assert [{:error, %Error{reason: :permission_denied, http_status: 403}}] =
               ExMaps.get_directions([item("burst#{i}")])
    end

    assert requests(counter) == 50
    assert List.keymember?(Application.started_applications(), :ex_maps, 0)
  end
end
