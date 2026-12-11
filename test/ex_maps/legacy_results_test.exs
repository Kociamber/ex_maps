defmodule ExMaps.LegacyResultsTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog, only: [capture_log: 1, with_log: 1]

  alias ExMaps.{Error, FakeGoogle}

  @key "TEST_SECRET_KEY"
  @d %{origin: "A", destination: "B"}
  @m %{origins: ["A"], destinations: ["B"]}

  setup {FakeGoogle, :setup_bypass}

  setup %{bypass: bypass} do
    test_pid = self()

    for path <- ["/maps/api/directions/json", "/maps/api/distancematrix/json"] do
      Bypass.stub(bypass, "GET", path, fn conn ->
        send(test_pid, :called)
        FakeGoogle.json_response(conn, 200, %{"status" => "OK"})
      end)
    end

    :ok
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

  defp without_secret_leak(fun) do
    {result, log} = with_log(fun)
    refute log =~ @key
    refute inspect(result) =~ @key
    result
  end

  test "LW1: a duplicated :timeout is an :invalid_input error for every item, no request" do
    error =
      {:error,
       %Error{
         reason: :invalid_input,
         details: {:invalid_option, :timeout},
         message: "option :timeout is given more than once"
       }}

    assert without_secret_leak(fn -> ExMaps.get_directions([@d, @d], timeout: 1, timeout: 2) end) ==
             [error, error]

    refute_received :called
  end

  test "LW2: an invalid config :max_concurrency is an :invalid_config error, no request" do
    put_env(:max_concurrency, 0)

    assert without_secret_leak(fn -> ExMaps.get_distance_matrix([@m]) end) == [
             {:error,
              %Error{
                reason: :invalid_config,
                details: {:invalid_config, :max_concurrency},
                message: "config :ex_maps, :max_concurrency must be a positive integer"
              }}
           ]

    refute_received :called
  end

  test "LW3: options that are not a list are an :invalid_input error, no request" do
    assert [
             {:error,
              %Error{
                reason: :invalid_input,
                details: {:invalid_request, :expected_keyword_options}
              }}
           ] = without_secret_leak(fn -> ExMaps.get_directions([@d], %{units: :metric}) end)

    refute_received :called
  end

  test "LW4: a crashing item is :worker_crashed and the crash log has no request values" do
    put_env(:legacy_base_url, :invalid)

    log =
      capture_log(fn ->
        assert [{:error, %Error{reason: :worker_crashed}}] =
                 ExMaps.get_directions([%{origin: "SECRET_PLACE", destination: "B"}])
      end)

    assert log =~ "ArgumentError"
    refute log =~ "SECRET_PLACE"
    refute log =~ @key
    refute_received :called
  end
end
