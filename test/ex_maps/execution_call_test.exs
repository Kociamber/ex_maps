defmodule ExMaps.ExecutionCallTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog, only: [capture_log: 1]

  alias ExMaps.{Error, Execution}

  @secret "SECRET_PLACE"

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

  defp build(opts) do
    send(self(), {:built, opts})
    {:ok, @secret}
  end

  defp send_request(built), do: {:ok, built}

  test "X1. an invalid :timeout is an :invalid_input error and nothing is built" do
    assert Execution.call([timeout: 0], &build/1, &send_request/1) ==
             {:error,
              %Error{
                reason: :invalid_input,
                details: {:invalid_option, :timeout},
                message: "invalid value for option :timeout"
              }}

    refute_received {:built, _opts}
  end

  test "X2. a repeated :timeout is an :invalid_input error" do
    assert {:error,
            %Error{
              reason: :invalid_input,
              details: {:invalid_option, :timeout},
              message: "option :timeout is given more than once"
            }} = Execution.call([timeout: 100, timeout: 200], &build/1, &send_request/1)

    refute_received {:built, _opts}
  end

  test "X3. an invalid config :timeout is :invalid_config, after a failing build" do
    put_env(:timeout, 0)

    assert Execution.call([units: :metric], &build/1, &send_request/1) ==
             {:error,
              %Error{
                reason: :invalid_config,
                details: {:invalid_config, :timeout},
                message: "config :ex_maps, :timeout must be a positive integer"
              }}

    assert_received {:built, [units: :metric]}

    build_error = {:error, %Error{reason: :invalid_input, details: {:unknown_option, :units}}}

    assert Execution.call([units: :metric], fn _opts -> build_error end, &send_request/1) ==
             build_error
  end

  test "X4. a send slower than :timeout is a :timeout error" do
    slow_send = fn _built ->
      Process.sleep(300)
      {:ok, :late}
    end

    assert Execution.call([timeout: 100], &build/1, slow_send) ==
             {:error, %Error{reason: :timeout, message: "no response within 100 ms"}}
  end

  test "X5. a crashing send is :worker_crashed and the log has no request value" do
    log =
      capture_log(fn ->
        assert Execution.call([], &build/1, fn _built -> raise ArgumentError, "boom" end) ==
                 {:error, %Error{reason: :worker_crashed, message: "the request process crashed"}}
      end)

    assert log =~ "ArgumentError"
    refute log =~ @secret
  end
end
