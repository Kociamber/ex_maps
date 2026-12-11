defmodule ExMaps.TimeZone.RequestTest do
  use ExUnit.Case, async: true

  alias ExMaps.Error
  alias ExMaps.TimeZone.Request

  @path "/maps/api/timezone/json"
  @location {39.603481, -119.682251}
  @params [{"location", "39.603481,-119.682251"}, {"timestamp", "1331161200"}]

  defp assert_invalid(result, details),
    do: assert({:error, %Error{reason: :invalid_input, details: ^details}} = result)

  test "T1. Unix seconds are sent as timestamp after location" do
    assert Request.time_zone(@location, timestamp: 1_331_161_200) ==
             {:ok, %{path: @path, params: @params}}
  end

  test "T2. a DateTime is sent as Unix seconds" do
    assert Request.time_zone(@location, timestamp: ~U[2012-03-07 23:00:00Z]) ==
             {:ok, %{path: @path, params: @params}}
  end

  test "T3. timestamp defaults to the current time" do
    assert {:ok, %{params: [{"location", _location}, {"timestamp", timestamp}]}} =
             Request.time_zone(@location, [])

    assert abs(String.to_integer(timestamp) - System.os_time(:second)) <= 5
  end

  test "T4. language is appended" do
    assert Request.time_zone(@location, timestamp: 1_331_161_200, language: "pl") ==
             {:ok, %{path: @path, params: @params ++ [{"language", "pl"}]}}
  end

  test "T5. a negative timestamp is invalid; an out-of-range location is :invalid_coordinates" do
    assert_invalid(Request.time_zone(@location, timestamp: -1), {:invalid_option, :timestamp})
    assert_invalid(Request.time_zone({0, 181}, []), {:invalid_request, :invalid_coordinates})
  end
end
