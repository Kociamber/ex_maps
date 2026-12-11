defmodule ExMaps.Places.RequestTest do
  use ExUnit.Case, async: true

  alias ExMaps.Error
  alias ExMaps.Places.Request

  @krakow %{"latitude" => 50.06, "longitude" => 19.94}
  @rectangle {:rectangle, {50.0, 19.8}, {50.1, 20.0}}
  @rectangle_json %{
    "rectangle" => %{
      "low" => %{"latitude" => 50.0, "longitude" => 19.8},
      "high" => %{"latitude" => 50.1, "longitude" => 20.0}
    }
  }

  defp assert_invalid(result, details),
    do: assert({:error, %Error{reason: :invalid_input, details: ^details}} = result)

  test "P1. a text search posts textQuery with the IDs Only mask" do
    assert Request.text_search("pizza in Kraków", []) ==
             {:ok,
              %{
                method: :post,
                path: "/v1/places:searchText",
                query: [],
                body: %{"textQuery" => "pizza in Kraków"},
                field_mask: "places.id,nextPageToken"
              }}
  end

  test "P2. every text search option maps to its camelCase JSON field" do
    assert {:ok, %{body: body}} =
             Request.text_search("pizza",
               included_type: "restaurant",
               strict_type_filtering: true,
               include_pure_service_area_businesses: false,
               open_now: true,
               language_code: "pl",
               region_code: "pl",
               location_bias: {:circle, {50.06, 19.94}, 1000},
               min_rating: 4.5,
               price_levels: [:moderate, :very_expensive],
               rank_preference: :distance,
               page_size: 10,
               page_token: "next"
             )

    assert body == %{
             "textQuery" => "pizza",
             "includedType" => "restaurant",
             "strictTypeFiltering" => true,
             "includePureServiceAreaBusinesses" => false,
             "openNow" => true,
             "languageCode" => "pl",
             "regionCode" => "pl",
             "locationBias" => %{"circle" => %{"center" => @krakow, "radius" => 1000.0}},
             "minRating" => 4.5,
             "priceLevels" => ["PRICE_LEVEL_MODERATE", "PRICE_LEVEL_VERY_EXPENSIVE"],
             "rankPreference" => "DISTANCE",
             "pageSize" => 10,
             "pageToken" => "next"
           }

    assert {:ok, %{body: %{"locationRestriction" => @rectangle_json}}} =
             Request.text_search("pizza", location_restriction: @rectangle)
  end

  test "P3. a text search with both location bias and restriction is incompatible" do
    assert Request.text_search("pizza",
             location_bias: {:circle, {50.06, 19.94}, 1000},
             location_restriction: @rectangle
           ) ==
             {:error,
              %Error{
                reason: :invalid_input,
                details: {:incompatible_option, :location_restriction},
                message: "location_restriction cannot be combined with location_bias"
              }}
  end

  test "P4. a circle is not a valid text search location restriction" do
    assert_invalid(
      Request.text_search("pizza", location_restriction: {:circle, {50.06, 19.94}, 1000}),
      {:invalid_option, :location_restriction}
    )
  end

  test "P5. a rating off the 0.5 grid, page size 21 and a free price level are invalid" do
    assert_invalid(Request.text_search("pizza", min_rating: 4.3), {:invalid_option, :min_rating})
    assert_invalid(Request.text_search("pizza", page_size: 21), {:invalid_option, :page_size})

    assert_invalid(
      Request.text_search("pizza", price_levels: [:free]),
      {:invalid_option, :price_levels}
    )
  end

  test "P6. fields replace the default mask" do
    assert {:ok, %{field_mask: "places.displayName,places.formattedAddress", body: body}} =
             Request.text_search("pizza",
               fields: ["places.displayName", "places.formattedAddress"]
             )

    assert body == %{"textQuery" => "pizza"}
  end

  test "P7. a field path with a space is invalid" do
    assert_invalid(Request.text_search("pizza", fields: ["a b"]), {:invalid_option, :fields})
  end

  test "P8. a nearby search restricts to a circle with the Pro mask" do
    assert Request.nearby_search({50.06, 19.94}, 500,
             included_types: ["restaurant"],
             max_result_count: 5,
             rank_preference: :distance
           ) ==
             {:ok,
              %{
                method: :post,
                path: "/v1/places:searchNearby",
                query: [],
                body: %{
                  "locationRestriction" => %{
                    "circle" => %{"center" => @krakow, "radius" => 500.0}
                  },
                  "includedTypes" => ["restaurant"],
                  "maxResultCount" => 5,
                  "rankPreference" => "DISTANCE"
                },
                field_mask: "places.id,places.displayName,places.formattedAddress,places.location"
              }}
  end

  test "P9. a nearby radius of 0, above 50000 or not a number is :invalid_radius" do
    for radius <- [0, 50_001, "500"] do
      assert Request.nearby_search({50.06, 19.94}, radius, []) ==
               {:error,
                %Error{
                  reason: :invalid_input,
                  details: {:invalid_request, :invalid_radius},
                  message: "radius must be a number above 0 and at most 50000"
                }}
    end
  end

  test "P10. more than 50 included types are invalid" do
    types = for n <- 1..51, do: "type_#{n}"

    assert_invalid(
      Request.nearby_search({50.06, 19.94}, 500, included_types: types),
      {:invalid_option, :included_types}
    )
  end

  test "P11. place details is a GET with query options and the Essentials mask" do
    assert Request.place_details("ChIJN1t_tDeuEmsRUsoyG83frY4",
             session_token: "t",
             language_code: "pl"
           ) ==
             {:ok,
              %{
                method: :get,
                path: "/v1/places/ChIJN1t_tDeuEmsRUsoyG83frY4",
                query: [{"languageCode", "pl"}, {"sessionToken", "t"}],
                body: nil,
                field_mask: "id,formattedAddress,location"
              }}
  end

  test "P12. a resource name, a path or an empty string is not a place ID" do
    for place_id <- ["places/ChIJN1t_tDeuEmsRUsoyG83frY4", "../x", ""] do
      assert Request.place_details(place_id, []) ==
               {:error,
                %Error{
                  reason: :invalid_input,
                  details: {:invalid_request, :expected_place_id},
                  message: "expected a place ID of letters, digits, _ and -"
                }}
    end
  end

  test "P13. every autocomplete option maps to its camelCase JSON field, with no mask" do
    assert Request.autocomplete("Piz",
             session_token: "t",
             included_primary_types: ["restaurant"],
             include_query_predictions: true,
             include_pure_service_area_businesses: true,
             included_region_codes: ["pl"],
             input_offset: 3,
             language_code: "pl",
             region_code: "pl",
             location_restriction: {:circle, {50.06, 19.94}, 1000.5},
             origin: {50.06, 19.94}
           ) ==
             {:ok,
              %{
                method: :post,
                path: "/v1/places:autocomplete",
                query: [],
                body: %{
                  "input" => "Piz",
                  "sessionToken" => "t",
                  "includedPrimaryTypes" => ["restaurant"],
                  "includeQueryPredictions" => true,
                  "includePureServiceAreaBusinesses" => true,
                  "includedRegionCodes" => ["pl"],
                  "inputOffset" => 3,
                  "languageCode" => "pl",
                  "regionCode" => "pl",
                  "locationRestriction" => %{
                    "circle" => %{"center" => @krakow, "radius" => 1000.5}
                  },
                  "origin" => @krakow
                },
                field_mask: nil
              }}

    assert {:ok, %{body: %{"locationBias" => @rectangle_json}}} =
             Request.autocomplete("Piz", location_bias: @rectangle)
  end

  test "P14. more than 5 primary types or 15 region codes are invalid" do
    assert_invalid(
      Request.autocomplete("Piz", included_primary_types: List.duplicate("restaurant", 6)),
      {:invalid_option, :included_primary_types}
    )

    assert_invalid(
      Request.autocomplete("Piz", included_region_codes: List.duplicate("pl", 16)),
      {:invalid_option, :included_region_codes}
    )
  end

  test "P15. an empty autocomplete input is :expected_text" do
    assert Request.autocomplete("", []) ==
             {:error,
              %Error{
                reason: :invalid_input,
                details: {:invalid_request, :expected_text},
                message: "expected a non-empty string"
              }}
  end

  test "P16. a photo is a GET on the media path that skips the redirect" do
    assert Request.photo_media("places/ChIJ/photos/AUc7tX", max_width_px: 400) ==
             {:ok,
              %{
                method: :get,
                path: "/v1/places/ChIJ/photos/AUc7tX/media",
                query: [{"maxWidthPx", "400"}, {"skipHttpRedirect", "true"}],
                body: nil,
                field_mask: nil
              }}
  end

  test "P17. a photo needs a size within 1..4800" do
    assert Request.photo_media("places/ChIJ/photos/AUc7tX", []) ==
             {:error,
              %Error{
                reason: :invalid_input,
                details: {:invalid_request, :expected_photo_size},
                message: "expected max_width_px or max_height_px"
              }}

    assert_invalid(
      Request.photo_media("places/ChIJ/photos/AUc7tX", max_height_px: 4801),
      {:invalid_option, :max_height_px}
    )
  end

  test "P18. a place name is not a photo name" do
    assert Request.photo_media("places/x", max_width_px: 400) ==
             {:error,
              %Error{
                reason: :invalid_input,
                details: {:invalid_request, :expected_photo_name},
                message: "expected a photo name places/PLACE_ID/photos/PHOTO_REFERENCE"
              }}
  end

  test "P19. new session tokens are distinct UUIDv4 strings" do
    uuid_v4 = ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/
    first = Request.new_session_token()
    second = Request.new_session_token()

    assert first =~ uuid_v4
    assert second =~ uuid_v4
    assert first != second
  end
end
