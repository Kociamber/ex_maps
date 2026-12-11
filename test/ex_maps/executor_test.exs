defmodule ExMaps.ExecutorTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog, only: [capture_log: 1]

  alias ExMaps.{
    DirectionsCoordinator,
    DistanceMatrixCoordinator,
    Executor,
    FakeGoogle,
    MainCoordinator
  }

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

  defp origins(results), do: Enum.map(results, & &1["origin"])

  test "(a) a fast call does not wait behind a slow one", %{bypass: bypass, counter: counter} do
    stub_google(bypass, counter)

    slow = Task.async(fn -> ExMaps.get_directions([item("slow", 1_000)]) end)
    Process.sleep(50)
    {elapsed_us, fast} = :timer.tc(fn -> ExMaps.get_directions([item("fast")]) end)

    assert origins(fast) == ["fast@0"]
    assert elapsed_us < 700_000
    assert origins(Task.await(slow)) == ["slow@1000"]
  end

  test "(b) a crashing item becomes {:error, :worker_crashed} and nothing else is affected", %{
    bypass: bypass,
    counter: counter
  } do
    stub_google(bypass, counter)
    other_caller = Task.async(fn -> ExMaps.get_directions([item("other", 300)]) end)

    capture_log(fn ->
      assert Executor.run(
               [1, :boom, 3],
               fn
                 :boom -> raise "x"
                 i -> {:ok, i}
               end,
               []
             ) == [{:ok, 1}, {:error, :worker_crashed}, {:ok, 3}]
    end)

    assert origins(Task.await(other_caller)) == ["other@300"]
  end

  test "(c) results follow input order", %{bypass: bypass, counter: counter} do
    stub_google(bypass, counter)
    items = Enum.map([500, 100, 300, 0, 200], &item("order#{&1}", &1))

    assert items |> ExMaps.get_directions() |> origins() == Enum.map(items, & &1.origin)
    assert max_in_flight(counter) >= 2
  end

  test "(d) an item slower than :timeout returns {:error, :timeout} without an exit", %{
    bypass: bypass,
    counter: counter
  } do
    Process.flag(:trap_exit, true)
    stub_google(bypass, counter)

    {elapsed_us, result} =
      :timer.tc(fn -> ExMaps.get_directions([item("late", 1_500)], timeout: 200) end)

    assert result == [{:error, :timeout}]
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
    test "#{key}: #{inspect(value)} returns {:error, {:invalid_option, #{inspect(key)}}} per item",
         %{bypass: bypass, counter: counter} do
      stub_google(bypass, counter)
      options = [{unquote(key), unquote(Macro.escape(value))}]
      error = {:error, {:invalid_option, unquote(key)}}

      assert ExMaps.get_directions([item("a"), item("b")], options) == [error, error]

      assert ExMaps.get_distance_matrix([%{origins: ["a@0"], destinations: ["b"]}], options) ==
               [error]

      assert requests(counter) == 0
    end
  end

  test "an invalid configured value is rejected like an invalid option", %{
    bypass: bypass,
    counter: counter
  } do
    put_env(:timeout, :infinity)
    stub_google(bypass, counter)

    assert ExMaps.get_directions([item("a")]) == [{:error, {:invalid_option, :timeout}}]
    assert requests(counter) == 0
  end

  test "(g) no coordinator processes; deprecated shims behave like ExMaps", %{
    bypass: bypass,
    counter: counter
  } do
    stub_google(bypass, counter)

    for coordinator <- [DirectionsCoordinator, DistanceMatrixCoordinator, MainCoordinator] do
      assert Process.whereis(coordinator) == nil
      assert coordinator.start_link() == :ignore
      assert coordinator.start_link(name: coordinator) == :ignore
    end

    child_ids =
      for {id, _pid, _type, _modules} <- Supervisor.which_children(ExMaps.Supervisor), do: id

    assert MapSet.new(child_ids) ==
             MapSet.new([ExMaps.TaskSupervisor, ExMaps.Finch, ExMaps.Cache])

    directions = [item("shim")]
    matrix = [%{origins: ["shim-matrix@0"], destinations: ["B"]}]

    assert DirectionsCoordinator.spawn_workers(directions, []) ==
             ExMaps.get_directions(directions, [])

    assert DistanceMatrixCoordinator.spawn_workers(matrix, []) ==
             ExMaps.get_distance_matrix(matrix, [])

    assert origins(ExMaps.get_directions(directions)) == ["shim@0"]
  end

  test "(h) a burst of 403 responses leaves :ex_maps running", %{
    bypass: bypass,
    counter: counter
  } do
    stub_google(bypass, counter, 403)

    for i <- 1..50 do
      assert [{:error, :forbidden, _body}] = ExMaps.get_directions([item("burst#{i}")])
    end

    assert requests(counter) == 50
    assert List.keymember?(Application.started_applications(), :ex_maps, 0)
  end
end
