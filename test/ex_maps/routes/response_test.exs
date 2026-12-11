defmodule ExMaps.Routes.ResponseTest do
  use ExUnit.Case, async: true

  alias ExMaps.Error
  alias ExMaps.Routes.Response

  @secret "SECRET_PLACE"

  defp classify(fun, response) do
    result = apply(Response, fun, [response])
    refute inspect(result) =~ @secret
    result
  end

  defp google_body(status, overrides \\ %{}) do
    Jason.encode!(%{
      "error" =>
        Map.merge(
          %{
            "code" => status,
            "message" => "m",
            "status" => "S",
            "details" => [%{"reason" => "R"}]
          },
          overrides
        )
    })
  end

  describe "status table" do
    for {statuses, reason} <- [
          {[400], :bad_request},
          {[401], :unauthenticated},
          {[403], :permission_denied},
          {[404], :not_found},
          {[429], :rate_limited},
          {[500, 503, 504], :server_error},
          {[201, 302, 409, 499], :unexpected_status}
        ],
        status <- statuses,
        fun <- [:routes, :matrix] do
      test "#{fun}: HTTP #{status} is #{inspect(reason)}" do
        assert classify(unquote(fun), {:ok, unquote(status), google_body(unquote(status))}) ==
                 {:error,
                  %Error{
                    reason: unquote(reason),
                    http_status: unquote(status),
                    google_status: "S",
                    message: "m",
                    details: [%{"reason" => "R"}]
                  }}
      end
    end
  end

  describe "error body variants" do
    test "a list-wrapped error is read like an unwrapped one" do
      error = %{"code" => 403, "message" => "m", "status" => "S", "details" => [%{"r" => 1}]}
      wrapped = Jason.encode!([%{"error" => error}])
      unwrapped = Jason.encode!(%{"error" => error})

      for fun <- [:routes, :matrix] do
        assert classify(fun, {:ok, 403, wrapped}) == classify(fun, {:ok, 403, unwrapped})

        assert {:error, %Error{google_status: "S", message: "m", details: [%{"r" => 1}]}} =
                 classify(fun, {:ok, 403, wrapped})
      end
    end

    test "missing or non-list details become []" do
      no_details =
        Jason.encode!(%{"error" => %{"code" => 403, "message" => "m", "status" => "S"}})

      assert {:error, %Error{details: []}} = classify(:routes, {:ok, 403, no_details})

      assert {:error, %Error{details: []}} =
               classify(:routes, {:ok, 403, google_body(403, %{"details" => "x"})})
    end

    for message <- ["", 1] do
      test "message #{inspect(message)} falls back to the HTTP status" do
        body = google_body(403, %{"message" => unquote(message)})

        assert {:error, %Error{message: "Google returned HTTP 403", google_status: "S"}} =
                 classify(:routes, {:ok, 403, body})
      end
    end

    test "a non-string status is nil" do
      assert {:error, %Error{google_status: nil, message: "m"}} =
               classify(:routes, {:ok, 403, google_body(403, %{"status" => 7})})
    end

    for body <- [
          "<html>SECRET_PLACE",
          "",
          ~s({"foo":"SECRET_PLACE"}),
          "[]",
          ~s({"error":"SECRET_PLACE"})
        ],
        fun <- [:routes, :matrix] do
      test "#{fun}: a non-Google body #{inspect(body)} uses the fallback" do
        assert classify(unquote(fun), {:ok, 403, unquote(body)}) ==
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

  describe "routes 200" do
    test "a JSON object is returned unchanged" do
      assert classify(:routes, {:ok, 200, ~s({"routes":[]})}) == {:ok, %{"routes" => []}}
      assert classify(:routes, {:ok, 200, "{}"}) == {:ok, %{}}
    end

    for body <- ["[]", ~s("SECRET_PLACE"), "null", "1"] do
      test "#{inspect(body)} is an unexpected body" do
        assert classify(:routes, {:ok, 200, unquote(body)}) ==
                 {:error,
                  %Error{
                    reason: :invalid_response,
                    details: :unexpected_body,
                    http_status: 200,
                    message: "the response body is not a JSON object"
                  }}
      end
    end

    for body <- ["nope SECRET_PLACE", ""] do
      test "#{inspect(body)} is invalid JSON" do
        assert classify(:routes, {:ok, 200, unquote(body)}) ==
                 {:error,
                  %Error{
                    reason: :invalid_response,
                    details: :invalid_json,
                    http_status: 200,
                    message: "the response body is not valid JSON"
                  }}
      end
    end
  end

  describe "matrix 200" do
    test "an empty array is an empty list" do
      assert classify(:matrix, {:ok, 200, "[]"}) == {:ok, []}
    end

    for body <- ["{}", "[1]", ~s([{"originIndex":0},"SECRET_PLACE"]), "null"] do
      test "#{inspect(body)} is an unexpected body" do
        assert classify(:matrix, {:ok, 200, unquote(body)}) ==
                 {:error,
                  %Error{
                    reason: :invalid_response,
                    details: :unexpected_body,
                    http_status: 200,
                    message: "the response body is not a JSON array of objects"
                  }}
      end
    end

    test "invalid JSON" do
      assert classify(:matrix, {:ok, 200, "nope SECRET_PLACE"}) ==
               {:error,
                %Error{
                  reason: :invalid_response,
                  details: :invalid_json,
                  http_status: 200,
                  message: "the response body is not valid JSON"
                }}
    end

    test "missing indices are set to 0 and the input order is kept" do
      body = Jason.encode!([%{"duration" => "2s"}, %{"duration" => "1s"}])

      assert classify(:matrix, {:ok, 200, body}) ==
               {:ok,
                [
                  %{"originIndex" => 0, "destinationIndex" => 0, "duration" => "2s"},
                  %{"originIndex" => 0, "destinationIndex" => 0, "duration" => "1s"}
                ]}
    end

    test "other fields are kept intact" do
      element = %{
        "originIndex" => 0,
        "destinationIndex" => 0,
        "localizedValues" => %{"distance" => %{"text" => "1 km"}}
      }

      assert classify(:matrix, {:ok, 200, Jason.encode!([element])}) == {:ok, [element]}
    end
  end

  describe "stream errors" do
    test "an element with an error makes the call an error" do
      body =
        Jason.encode!([
          %{"originIndex" => 0, "destinationIndex" => 0, "status" => %{}},
          %{
            "error" => %{
              "code" => 429,
              "status" => "RESOURCE_EXHAUSTED",
              "message" => "Quota exceeded."
            }
          }
        ])

      assert classify(:matrix, {:ok, 200, body}) ==
               {:error,
                %Error{
                  reason: :rate_limited,
                  http_status: 200,
                  google_status: "RESOURCE_EXHAUSTED",
                  message: "Quota exceeded.",
                  details: []
                }}
    end

    test "an error without code or message uses the stream fallback" do
      body = Jason.encode!([%{"error" => %{"status" => "UNAVAILABLE"}}])

      assert classify(:matrix, {:ok, 200, body}) ==
               {:error,
                %Error{
                  reason: :unexpected_status,
                  http_status: 200,
                  google_status: "UNAVAILABLE",
                  message: "Google returned an error in the response",
                  details: []
                }}
    end
  end

  describe "transport and key errors" do
    for {reason, details, message} <- [
          {:econnrefused, {:transport, :econnrefused}, "transport error: :econnrefused"},
          {:timeout, {:transport, :timeout}, "transport error: :timeout"},
          {:checkout_timeout, {:transport, :checkout_timeout},
           "transport error: :checkout_timeout"},
          {{:tls_alert, {:handshake_failure, ~c"SECRET_PLACE"}}, {:transport, :tls_alert},
           "transport error: :tls_alert"},
          {"SECRET_PLACE", {:transport, :unknown}, "transport error: :unknown"}
        ],
        fun <- [:routes, :matrix] do
      test "#{fun}: {:error, #{inspect(reason)}} is #{inspect(details)}" do
        assert classify(unquote(fun), {:error, unquote(Macro.escape(reason))}) ==
                 {:error,
                  %Error{
                    reason: :transport,
                    details: unquote(details),
                    message: unquote(message)
                  }}
      end
    end

    for fun <- [:routes, :matrix] do
      test "#{fun}: key errors" do
        assert classify(unquote(fun), {:error, :missing_api_key}) ==
                 {:error,
                  %Error{
                    reason: :missing_api_key,
                    message: "config :ex_maps, :api_key is missing or empty"
                  }}

        assert classify(unquote(fun), {:error, {:invalid_config, :api_key}}) ==
                 {:error,
                  %Error{
                    reason: :invalid_config,
                    details: {:invalid_config, :api_key},
                    message: "config :ex_maps, :api_key must be a string or a charlist"
                  }}
      end
    end
  end
end
