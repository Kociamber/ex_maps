defmodule ExMaps.CacheTest do
  use ExUnit.Case, async: false

  alias ExMaps.{Cache, FakeGoogle}
  alias Nebulex.Adapters.Local.Generation

  @item %{origin: "A", destination: "B"}
  @ok_body %{"status" => "OK", "routes" => []}

  setup {FakeGoogle, :setup_bypass}

  setup do
    previous = Application.fetch_env(:ex_maps, :cache)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:ex_maps, :cache, value)
        :error -> Application.delete_env(:ex_maps, :cache)
      end
    end)
  end

  defp enable_cache(config \\ []),
    do: Application.put_env(:ex_maps, :cache, Keyword.merge([enabled: true], config))

  defp serve(bypass, responses) do
    {:ok, agent} = Agent.start(fn -> %{responses: responses, count: 0} end)
    on_exit(fn -> Agent.stop(agent) end)

    for path <- ["/maps/api/directions/json", "/maps/api/distancematrix/json"] do
      Bypass.stub(bypass, "GET", path, fn conn ->
        {status, body} = Agent.get_and_update(agent, &next_response/1)
        FakeGoogle.json_response(conn, status, body)
      end)
    end

    agent
  end

  defp next_response(%{responses: [last], count: count} = state),
    do: {last, %{state | count: count + 1}}

  defp next_response(%{responses: [next | rest], count: count}),
    do: {next, %{responses: rest, count: count + 1}}

  defp upstream_requests(agent), do: Agent.get(agent, & &1.count)

  test "(a) the cache is off by default", %{bypass: bypass} do
    agent = serve(bypass, [{200, @ok_body}])

    assert ExMaps.get_directions([@item]) == [@ok_body]
    assert ExMaps.get_directions([@item]) == [@ok_body]
    assert upstream_requests(agent) == 2
    assert Cache.count_all() == 0
  end

  test "(b) equivalent option lists share one entry", %{bypass: bypass} do
    enable_cache()
    agent = serve(bypass, [{200, @ok_body}])

    for options <- [
          [units: :metric, language: "pl"],
          [language: "pl", units: :metric],
          [language: "pl", units: :metric, ttl: 1_000],
          [units: :metric, language: "pl", protocol: :https, unknown: 1]
        ] do
      assert ExMaps.get_directions([@item], options) == [@ok_body]
    end

    assert upstream_requests(agent) == 1
  end

  test "execution options do not change the key", %{bypass: bypass} do
    enable_cache()
    agent = serve(bypass, [{200, @ok_body}])

    assert ExMaps.get_directions([@item], timeout: 1_000) == [@ok_body]
    assert ExMaps.get_directions([@item], max_concurrency: 3, ttl: 5_000) == [@ok_body]
    assert ExMaps.get_directions([@item]) == [@ok_body]

    assert upstream_requests(agent) == 1
    assert Cache.count_all() == 1

    assert Cache.get({:directions, [{"origin", "A"}, {"destination", "B"}]}) == @ok_body
  end

  test "the service is part of the key", %{bypass: bypass} do
    enable_cache()
    agent = serve(bypass, [{200, @ok_body}])

    assert ExMaps.get_directions([@item]) == [@ok_body]
    assert ExMaps.get_distance_matrix([%{origins: ["A"], destinations: ["B"]}]) == [@ok_body]

    assert upstream_requests(agent) == 2
    assert Cache.get({:distance_matrix, [{"origins", "A"}, {"destinations", "B"}]}) == @ok_body
  end

  test "(c) a server error is not cached and the recovery is seen", %{bypass: bypass} do
    enable_cache()
    agent = serve(bypass, [{500, %{}}, {200, @ok_body}])

    assert [{:error, :server_error, _body}] = ExMaps.get_directions([@item])
    assert ExMaps.get_directions([@item]) == [@ok_body]
    assert ExMaps.get_directions([@item]) == [@ok_body]
    assert upstream_requests(agent) == 2
  end

  test "(d) a REQUEST_DENIED body is not cached", %{bypass: bypass} do
    enable_cache()
    denied = %{"status" => "REQUEST_DENIED", "error_message" => "denied"}
    agent = serve(bypass, [{200, denied}])

    assert ExMaps.get_directions([@item]) == [denied]
    assert ExMaps.get_directions([@item]) == [denied]
    assert upstream_requests(agent) == 2
    assert Cache.count_all() == 0
  end

  test "non-OK bodies and error terms are never stored", %{bypass: bypass} do
    enable_cache()
    zero_results = %{"status" => "ZERO_RESULTS", "routes" => []}
    agent = serve(bypass, [{200, zero_results}, {429, %{}}, {403, %{}}])

    assert ExMaps.get_directions([@item]) == [zero_results]
    assert [{:error, :too_many_requests, _body}] = ExMaps.get_directions([@item])
    assert [{:error, :forbidden, _body}] = ExMaps.get_directions([@item])
    assert upstream_requests(agent) == 3
    assert Cache.count_all() == 0
  end

  test "(e) an entry expires after the per-call ttl", %{bypass: bypass} do
    enable_cache()
    agent = serve(bypass, [{200, @ok_body}])

    assert ExMaps.get_directions([@item], ttl: 50) == [@ok_body]
    assert ExMaps.get_directions([@item], ttl: 50) == [@ok_body]
    assert upstream_requests(agent) == 1

    Process.sleep(100)

    assert ExMaps.get_directions([@item], ttl: 50) == [@ok_body]
    assert upstream_requests(agent) == 2
  end

  test "the configured ttl applies when no ttl option is given", %{bypass: bypass} do
    enable_cache(ttl: 50)
    agent = serve(bypass, [{200, @ok_body}])

    assert ExMaps.get_directions([@item]) == [@ok_body]
    Process.sleep(100)
    assert ExMaps.get_directions([@item]) == [@ok_body]
    assert upstream_requests(agent) == 2
  end

  test "(f) without host config the cache gets a one-hour GC interval and a size bound" do
    assert Application.get_env(:ex_maps, Cache) == nil

    state = :sys.get_state(Generation.server(Cache))
    assert state.gc_interval == 3_600_000
    assert state.max_size == 10_000
  end

  test "init/1 keeps host values over the defaults" do
    assert {:ok, config} = Cache.init(gc_interval: 5_000, otp_app: :ex_maps)
    assert config[:gc_interval] == 5_000
    assert config[:max_size] == 10_000
    assert config[:otp_app] == :ex_maps
  end

  test "(g) an invalid ttl option returns an error without a request", %{bypass: bypass} do
    agent = serve(bypass, [{200, @ok_body}])

    for config <- [[], [enabled: true]], ttl <- [:infinity, 0, -1, 1.5, "100"] do
      Application.put_env(:ex_maps, :cache, config)

      assert ExMaps.get_directions([@item, @item], ttl: ttl) == [
               {:error, {:invalid_option, :ttl}},
               {:error, {:invalid_option, :ttl}}
             ]
    end

    assert upstream_requests(agent) == 0
  end

  test "invalid cache config returns an error without a request", %{bypass: bypass} do
    agent = serve(bypass, [{200, @ok_body}])

    for {config, reason} <- [
          {[enabled: "yes"], {:invalid_config, {:cache, :enabled}}},
          {[enabled: true, ttl: :infinity], {:invalid_config, {:cache, :ttl}}},
          {[enabled: false, ttl: 0], {:invalid_config, {:cache, :ttl}}},
          {true, {:invalid_config, :cache}}
        ] do
      Application.put_env(:ex_maps, :cache, config)
      assert ExMaps.get_directions([@item]) == [{:error, reason}]
    end

    assert upstream_requests(agent) == 0
  end
end
