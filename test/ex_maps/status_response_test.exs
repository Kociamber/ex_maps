defmodule ExMaps.StatusResponseTest do
  use ExUnit.Case, async: true

  alias ExMaps.{Error, ResponseErrors, StatusResponse}

  test "S1. a status in ok_statuses is {:ok, map}" do
    body = JSON.encode!(%{"status" => "DATA_NOT_AVAILABLE", "results" => []})

    assert StatusResponse.classify({:ok, 200, body}, ["OK", "DATA_NOT_AVAILABLE"]) ==
             {:ok, %{"status" => "DATA_NOT_AVAILABLE", "results" => []}}
  end

  test "S2. the message falls back to errorMessage" do
    body = JSON.encode!(%{"status" => "REQUEST_DENIED", "errorMessage" => "m"})

    assert {:error,
            %Error{
              reason: :permission_denied,
              http_status: 200,
              google_status: "REQUEST_DENIED",
              message: "m"
            }} = StatusResponse.classify({:ok, 200, body})
  end

  test "J1. json_object returns an HTTP 200 JSON object" do
    assert ResponseErrors.json_object({:ok, 200, "{}"}) == {:ok, %{}}
  end

  test "J2. json_object rejects a 200 body that is not a JSON object" do
    assert {:error, %Error{reason: :invalid_response, details: :unexpected_body}} =
             ResponseErrors.json_object({:ok, 200, "[]"})

    assert {:error, %Error{reason: :invalid_response, details: :invalid_json}} =
             ResponseErrors.json_object({:ok, 200, "<html>"})
  end
end
