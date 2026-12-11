defmodule ExMaps.Legacy.ResponseTest do
  use ExUnit.Case, async: true

  alias ExMaps.Error
  alias ExMaps.Legacy.Response
  alias ExMaps.Routes.Request, as: RoutesRequest

  @secret "SECRET_PLACE"

  defp classify(response) do
    result = Response.classify(response)
    refute inspect(result) =~ @secret
    result
  end

  defp status_body(status, extra),
    do: Jason.encode!(Map.merge(%{"status" => status}, extra))

  describe "HTTP 200 body status" do
    for status <- ["OK", "ZERO_RESULTS"] do
      test "#{status} is {:ok, map}" do
        body = %{"status" => unquote(status), "error_message" => "m", "routes" => []}

        assert classify({:ok, 200, Jason.encode!(body)}) == {:ok, body}
      end
    end

    for {status, reason} <- [
          {"NOT_FOUND", :not_found},
          {"INVALID_REQUEST", :bad_request},
          {"MAX_WAYPOINTS_EXCEEDED", :bad_request},
          {"MAX_ROUTE_LENGTH_EXCEEDED", :bad_request},
          {"MAX_ELEMENTS_EXCEEDED", :bad_request},
          {"MAX_DIMENSIONS_EXCEEDED", :bad_request},
          {"REQUEST_DENIED", :permission_denied},
          {"OVER_DAILY_LIMIT", :permission_denied},
          {"OVER_QUERY_LIMIT", :rate_limited},
          {"UNKNOWN_ERROR", :server_error},
          {"SOMETHING_NEW", :unexpected_status}
        ] do
      test "#{status} is #{inspect(reason)}" do
        assert classify({:ok, 200, status_body(unquote(status), %{"error_message" => "m"})}) ==
                 {:error,
                  %Error{
                    reason: unquote(reason),
                    http_status: 200,
                    google_status: unquote(status),
                    message: "m",
                    details: []
                  }}
      end
    end
  end

  describe "HTTP 200 body variants" do
    for {name, extra} <- [
          {"no error_message", %{}},
          {"an empty error_message", %{"error_message" => ""}}
        ] do
      test "#{name} falls back to the status message" do
        assert classify({:ok, 200, status_body("REQUEST_DENIED", unquote(Macro.escape(extra)))}) ==
                 {:error,
                  %Error{
                    reason: :permission_denied,
                    http_status: 200,
                    google_status: "REQUEST_DENIED",
                    message: "Google returned status REQUEST_DENIED",
                    details: []
                  }}
      end
    end

    test "NOT_FOUND returns geocoded_waypoints as details" do
      waypoints = [%{"geocoder_status" => "ZERO_RESULTS"}]

      assert {:error, %Error{reason: :not_found, details: ^waypoints}} =
               classify(
                 {:ok, 200, status_body("NOT_FOUND", %{"geocoded_waypoints" => waypoints})}
               )
    end

    for body <- [%{"routes" => []}, %{"status" => 1}] do
      test "#{inspect(body)} has no status" do
        assert classify({:ok, 200, Jason.encode!(unquote(Macro.escape(body)))}) ==
                 {:error,
                  %Error{
                    reason: :invalid_response,
                    details: :unexpected_body,
                    http_status: 200,
                    message: "the response body has no status"
                  }}
      end
    end
  end

  describe "HTTP 200 unusable body" do
    for body <- ["<html>SECRET_PLACE", ""] do
      test "#{inspect(body)} is invalid JSON" do
        assert classify({:ok, 200, unquote(body)}) ==
                 {:error,
                  %Error{
                    reason: :invalid_response,
                    details: :invalid_json,
                    http_status: 200,
                    message: "the response body is not valid JSON"
                  }}
      end
    end

    test "a JSON array is not a JSON object" do
      assert classify({:ok, 200, "[]"}) ==
               {:error,
                %Error{
                  reason: :invalid_response,
                  details: :unexpected_body,
                  http_status: 200,
                  message: "the response body is not a JSON object"
                }}
    end
  end

  describe "non-200 with a legacy status body" do
    for {status, reason} <- [
          {400, :bad_request},
          {401, :unauthenticated},
          {403, :permission_denied},
          {404, :not_found},
          {429, :rate_limited},
          {500, :server_error},
          {503, :server_error},
          {302, :unexpected_status},
          {418, :unexpected_status}
        ] do
      test "HTTP #{status} is #{inspect(reason)}" do
        body = status_body("REQUEST_DENIED", %{"error_message" => "m"})

        assert classify({:ok, unquote(status), body}) ==
                 {:error,
                  %Error{
                    reason: unquote(reason),
                    http_status: unquote(status),
                    google_status: "REQUEST_DENIED",
                    message: "m",
                    details: []
                  }}
      end
    end
  end

  describe "non-200 with another body" do
    test "a Routes error body is read like in the Routes API" do
      body =
        Jason.encode!(%{
          "error" => %{
            "status" => "PERMISSION_DENIED",
            "message" => "x",
            "details" => [%{"reason" => "R"}]
          }
        })

      assert classify({:ok, 403, body}) ==
               {:error,
                %Error{
                  reason: :permission_denied,
                  http_status: 403,
                  google_status: "PERMISSION_DENIED",
                  message: "x",
                  details: [%{"reason" => "R"}]
                }}
    end

    for body <- ["<html>SECRET_PLACE", ""] do
      test "#{inspect(body)} gives the HTTP status message" do
        assert classify({:ok, 403, unquote(body)}) ==
                 {:error,
                  %Error{
                    reason: :permission_denied,
                    http_status: 403,
                    google_status: nil,
                    details: nil,
                    message: "Google returned HTTP 403"
                  }}
      end
    end
  end

  describe "transport errors" do
    for {reason, transport} <- [
          {:econnrefused, :econnrefused},
          {:timeout, :timeout},
          {:checkout_timeout, :checkout_timeout},
          {{:tls_alert, {:handshake_failure, ~c"x"}}, :tls_alert},
          {"weird", :unknown}
        ] do
      test "#{inspect(reason)} is {:transport, #{inspect(transport)}}" do
        assert {:error, %Error{reason: :transport, details: {:transport, unquote(transport)}}} =
                 classify({:error, unquote(Macro.escape(reason))})
      end
    end
  end

  describe "key errors" do
    test "a missing key" do
      assert classify({:error, :missing_api_key}) ==
               {:error,
                %Error{
                  reason: :missing_api_key,
                  message: "config :ex_maps, :api_key is missing or empty"
                }}
    end

    test "an invalid key" do
      assert classify({:error, {:invalid_config, :api_key}}) ==
               {:error,
                %Error{
                  reason: :invalid_config,
                  details: {:invalid_config, :api_key},
                  message: "config :ex_maps, :api_key must be a string or a charlist"
                }}
    end
  end

  describe "invalid_input/1" do
    for {details, routes_call} <- [
          {{:invalid_request, :expected_origin_and_destination},
           {:compute_routes, [%{origins: ["A"], destinations: ["B"]}, []]}},
          {{:invalid_request, :expected_origins_and_destinations},
           {:compute_route_matrix, [%{origin: "A", destination: "B"}, []]}},
          {{:invalid_request, :invalid_coordinates},
           {:compute_routes, [%{origin: {91, 0}, destination: "B"}, []]}}
        ] do
      test "#{inspect(details)} has the Routes message" do
        {fun, args} = unquote(Macro.escape(routes_call))

        assert {:error, %Error{details: unquote(details)} = routes_error} =
                 apply(RoutesRequest, fun, args)

        assert Response.invalid_input(unquote(details)) == {:error, routes_error}
      end
    end

    for {details, expected_details, message} <- [
          {{:invalid_request, :expected_keyword_options},
           {:invalid_request, :expected_keyword_options}, "options must be a keyword list"},
          {{:invalid_option, :mode}, {:invalid_option, :mode}, "invalid value for option :mode"},
          {{:unknown_option, :ttl}, {:unknown_option, :ttl}, "unknown option :ttl"},
          {:unsupported_output_format, {:invalid_option, :output_format},
           "output_format :xml is not supported"}
        ] do
      test "#{inspect(details)}" do
        assert Response.invalid_input(unquote(details)) ==
                 {:error,
                  %Error{
                    reason: :invalid_input,
                    details: unquote(expected_details),
                    message: unquote(message)
                  }}
      end
    end
  end
end
