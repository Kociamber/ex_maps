defmodule ExMaps.Elevation.RequestTest do
  use ExUnit.Case, async: true

  alias ExMaps.Elevation.Request
  alias ExMaps.Error

  @path "/maps/api/elevation/json"

  defp assert_invalid(result, details),
    do: assert({:error, %Error{reason: :invalid_input, details: ^details}} = result)

  test "E1. one location is sent as locations" do
    assert Request.elevation([{39.7391536, -104.9847034}], []) ==
             {:ok, %{path: @path, params: [{"locations", "39.7391536,-104.9847034"}]}}
  end

  test "E2. locations are joined with |" do
    assert Request.elevation([{39.7391536, -104.9847034}, {36.455556, -116.866667}], []) ==
             {:ok,
              %{
                path: @path,
                params: [{"locations", "39.7391536,-104.9847034|36.455556,-116.866667"}]
              }}
  end

  test "E3. an encoded polyline is sent with the enc: prefix" do
    assert Request.elevation({:polyline, "gfo}EtohhU"}, []) ==
             {:ok, %{path: @path, params: [{"locations", "enc:gfo}EtohhU"}]}}
  end

  test "E4. an empty list is :expected_locations" do
    assert Request.elevation([], []) ==
             {:error,
              %Error{
                reason: :invalid_input,
                details: {:invalid_request, :expected_locations},
                message:
                  "expected a non-empty list of {latitude, longitude} pairs or {:polyline, encoded}"
              }}
  end

  test "E5. more than 512 locations exceed the limit" do
    assert Request.elevation(List.duplicate({52.2297, 21.0122}, 513), []) ==
             {:error,
              %Error{
                reason: :invalid_input,
                details: {:limit_exceeded, :locations},
                message: "at most 512 locations"
              }}
  end

  test "E6. an out-of-range location is :invalid_coordinates" do
    assert_invalid(Request.elevation([{91, 0}], []), {:invalid_request, :invalid_coordinates})
  end

  test "E7. a path request sends path, then samples" do
    assert Request.elevation_along_path([{36.578581, -118.291994}, {36.23998, -116.83171}], 3, []) ==
             {:ok,
              %{
                path: @path,
                params: [
                  {"path", "36.578581,-118.291994|36.23998,-116.83171"},
                  {"samples", "3"}
                ]
              }}
  end

  test "E8. a one-point path is :expected_path; samples outside 1..512 are :invalid_samples" do
    assert_invalid(
      Request.elevation_along_path([{36.578581, -118.291994}], 3, []),
      {:invalid_request, :expected_path}
    )

    path = [{36.578581, -118.291994}, {36.23998, -116.83171}]

    for samples <- [0, 513, 1.5] do
      assert_invalid(
        Request.elevation_along_path(path, samples, []),
        {:invalid_request, :invalid_samples}
      )
    end
  end

  test "E9. samples is not an elevation option" do
    assert_invalid(
      Request.elevation([{39.7391536, -104.9847034}], samples: 3),
      {:unknown_option, :samples}
    )
  end
end
