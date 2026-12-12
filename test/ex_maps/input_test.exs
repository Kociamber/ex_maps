defmodule ExMaps.InputTest do
  use ExUnit.Case, async: true

  alias ExMaps.{Error, Input}

  test "V1. options that are not a keyword list are an :expected_keyword_options error" do
    assert {:error,
            %Error{
              reason: :invalid_input,
              details: {:invalid_request, :expected_keyword_options},
              message: "options must be a keyword list"
            }} = Input.check_options([1], [:a])
  end

  test "V2. an unknown key is an :unknown_option error" do
    assert Input.check_options([foo: 1], [:a]) ==
             {:error,
              %Error{
                reason: :invalid_input,
                details: {:unknown_option, :foo},
                message: "unknown option :foo"
              }}
  end

  test "V3. a repeated key is an :invalid_option error" do
    assert Input.check_options([a: 1, a: 2], [:a]) ==
             {:error,
              %Error{
                reason: :invalid_input,
                details: {:invalid_option, :a},
                message: "option :a is given more than once"
              }}
  end

  test "V4. a pair of numbers in range is a coordinate" do
    assert Input.lat_lng({52.2297, 21.0122}) == {:ok, {52.2297, 21.0122}}
  end

  test "V5. numbers out of range are :invalid_coordinates, other terms :error" do
    assert {:error,
            %Error{reason: :invalid_input, details: {:invalid_request, :invalid_coordinates}}} =
             Input.lat_lng({91, 0})

    assert Input.lat_lng({"52", 21}) == :error
  end

  test "V6. text is a non-empty UTF-8 binary" do
    assert Input.text("") == :error
    assert Input.text(<<0xFF>>) == :error
    assert Input.text("Łódź") == {:ok, "Łódź"}
  end

  test "V7. format_number drops trailing zeros and negative zero, keeping 7 decimals" do
    assert Input.format_number(1.0) == "1"
    assert Input.format_number(-0.0) == "0"
    assert Input.format_number(52.22967561) == "52.2296756"
  end

  test "V8. field_mask joins valid paths and rejects others" do
    assert Input.field_mask(["a.b", "*"]) == {:ok, "a.b,*"}
    assert Input.field_mask(["a b"]) == :error
  end

  test "V9. place_id accepts letters, digits, _ and - only" do
    assert Input.place_id("ChIJ_a-1") == {:ok, "ChIJ_a-1"}
    assert Input.place_id("a/b") == :error
    assert Input.place_id(:id) == :error
  end

  test "V10. lat_lng_param formats a pair with format_number" do
    assert Input.lat_lng_param({52.2300, -0.0}) == "52.23,0"
  end

  test "V11. collect keeps order and stops at the first non-:ok result" do
    assert Input.collect([1, 2], &{:ok, &1 * 2}) == {:ok, [2, 4]}
    assert Input.collect([1, 2], &if(&1 == 2, do: :error, else: {:ok, &1})) == :error
    assert Input.collect([1 | 2], &{:ok, &1}) == :error
  end

  test "V12. or_error turns only :error into an :invalid_input error" do
    assert {:error, %Error{reason: :invalid_input, details: {:invalid_option, :a}}} =
             Input.or_error(:error, {:invalid_option, :a})

    assert Input.or_error({:ok, 1}, {:invalid_option, :a}) == {:ok, 1}
  end
end
