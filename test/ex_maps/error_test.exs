defmodule ExMaps.ErrorTest do
  use ExUnit.Case, async: true

  alias ExMaps.Error

  test "every field defaults to nil" do
    assert %Error{reason: nil, details: nil, message: nil, http_status: nil, google_status: nil} =
             %Error{}
  end

  test "the message is the :message field" do
    assert Exception.message(%Error{reason: :invalid_input, message: "unknown option :foo"}) ==
             "unknown option :foo"
  end

  test "it can be raised" do
    assert_raise Error, "boom", fn -> raise Error, reason: :invalid_input, message: "boom" end
  end

  test "it is an exception" do
    assert is_exception(%Error{})
  end
end
