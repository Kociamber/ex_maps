defmodule ExMaps.Geocoding.RequestTest do
  use ExUnit.Case, async: true

  alias ExMaps.Error
  alias ExMaps.Geocoding.Request

  @path "/maps/api/geocode/json"

  defp assert_invalid(result, details),
    do: assert({:error, %Error{reason: :invalid_input, details: ^details}} = result)

  test "G1. an address is the only parameter" do
    assert Request.geocode("Plac Defilad 1, Warszawa", []) ==
             {:ok, %{path: @path, params: [{"address", "Plac Defilad 1, Warszawa"}]}}
  end

  test "G2. every geocode option follows the address in documented order" do
    assert Request.geocode("Warszawa",
             region: "pl",
             language: "pl",
             bounds: {{52.1, 20.8}, {52.4, 21.3}},
             components: [country: "PL", postal_code: "00-001"]
           ) ==
             {:ok,
              %{
                path: @path,
                params: [
                  {"address", "Warszawa"},
                  {"components", "country:PL|postal_code:00-001"},
                  {"bounds", "52.1,20.8|52.4,21.3"},
                  {"language", "pl"},
                  {"region", "pl"}
                ]
              }}
  end

  test "G3. nil with components sends components only" do
    assert Request.geocode(nil, components: [postal_code: "00-001"]) ==
             {:ok, %{path: @path, params: [{"components", "postal_code:00-001"}]}}
  end

  test "G4. nil without components is :expected_address_or_components" do
    assert Request.geocode(nil, []) ==
             {:error,
              %Error{
                reason: :invalid_input,
                details: {:invalid_request, :expected_address_or_components},
                message: "expected a non-empty address string, or nil with the :components option"
              }}
  end

  test "G5. an empty address is :expected_address_or_components" do
    assert_invalid(Request.geocode("", []), {:invalid_request, :expected_address_or_components})
  end

  test "G6. a repeated country component is invalid" do
    assert_invalid(
      Request.geocode("Warszawa", components: [country: "PL", country: "DE"]),
      {:invalid_option, :components}
    )
  end

  test "G7. an unsupported component is invalid" do
    assert_invalid(
      Request.geocode("Warszawa", components: [city: "Warszawa"]),
      {:invalid_option, :components}
    )
  end

  test "G8. a component value with a separator is invalid" do
    assert_invalid(
      Request.geocode("Warszawa", components: [locality: "a|b"]),
      {:invalid_option, :components}
    )
  end

  test "G9. bounds with an out-of-range corner are invalid" do
    assert_invalid(
      Request.geocode("Warszawa", bounds: {{91, 0}, {0, 0}}),
      {:invalid_option, :bounds}
    )
  end

  test "G10. unknown and duplicate options are rejected" do
    assert {:error, %Error{details: {:unknown_option, :foo}, message: "unknown option :foo"}} =
             Request.geocode("Warszawa", foo: 1)

    assert {:error,
            %Error{
              details: {:invalid_option, :language},
              message: "option :language is given more than once"
            }} = Request.geocode("Warszawa", language: "pl", language: "en")
  end

  test "G11. a reverse request sends latlng and the options in documented order" do
    assert Request.reverse_geocode({52.2297, 21.0122},
             language: "pl",
             location_type: [:rooftop, :approximate],
             result_type: ["street_address", "locality"]
           ) ==
             {:ok,
              %{
                path: @path,
                params: [
                  {"latlng", "52.2297,21.0122"},
                  {"result_type", "street_address|locality"},
                  {"location_type", "ROOFTOP|APPROXIMATE"},
                  {"language", "pl"}
                ]
              }}
  end

  test "G12. a reverse location must be an in-range pair of numbers" do
    assert_invalid(Request.reverse_geocode({91, 0}, []), {:invalid_request, :invalid_coordinates})

    assert Request.reverse_geocode("52,21", []) ==
             {:error,
              %Error{
                reason: :invalid_input,
                details: {:invalid_request, :expected_location},
                message: "expected a {latitude, longitude} pair of numbers"
              }}
  end

  test "G13. a place request sends place_id; other IDs are :expected_place_id" do
    assert Request.geocode_place("ChIJd8BlQ2BZwokRAFUEcm_qrcA", []) ==
             {:ok, %{path: @path, params: [{"place_id", "ChIJd8BlQ2BZwokRAFUEcm_qrcA"}]}}

    for place_id <- ["", "a/b"] do
      assert_invalid(Request.geocode_place(place_id, []), {:invalid_request, :expected_place_id})
    end
  end

  test "G14. bounds is not a reverse option" do
    assert_invalid(
      Request.reverse_geocode({52.2297, 21.0122}, bounds: {{52.1, 20.8}, {52.4, 21.3}}),
      {:unknown_option, :bounds}
    )
  end
end
