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
end
