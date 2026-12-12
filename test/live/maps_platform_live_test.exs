# Live S10 checks for Places (New), Geocoding, Elevation and Time Zone.
# Run:     MAPS_API_KEY=... mix test --only live test/live/maps_platform_live_test.exs
#          add MAPS_LIVE_PHOTOS=1 to also run LP4 (one Place Details Photos request, Enterprise).
# Enable:  Places API (New), Geocoding API, Elevation API, Time Zone API.
# Cost:    3 Text Search IDs Only (free, unlimited), 1 Autocomplete request, 1 Place Details
#          Essentials, 1 Nearby Search Pro, 3 Geocoding, 2 Elevation, 1 Time Zone; LP4 adds 1 Text
#          Search IDs Only, 1 Place Details IDs Only (both free) and 1 Place Details Photos. All
#          inside the monthly free usage; invalid-key calls (LX1-LX2) are rejected and not billed.
defmodule ExMaps.MapsPlatformLiveTest do
  use ExMaps.LiveCase, async: false

  alias ExMaps.{
    Elevation,
    Error,
    Geocoding,
    HTTP,
    Places,
    ResponseErrors,
    StatusResponse,
    TestEnv,
    TimeZone
  }

  @moduletag :live

  @place_query "Pałac Kultury i Nauki, Warszawa"
  @autocomplete_input "Pałac Kul"
  @warsaw {52.2297, 21.0122}
  @palace {52.2319, 21.0067}
  @photo_name_char ~r/\A[A-Za-z0-9_\/-]\z/
  @photos_skip if System.get_env("MAPS_LIVE_PHOTOS") == "1",
                 do: false,
                 else: "set MAPS_LIVE_PHOTOS=1 to run (bills one Place Details Photos request)"

  test "LP1 text_search returns place IDs with the default mask" do
    result = Places.text_search(@place_query)

    report(:lp1_text_search, text_search_facts(result))
    assert {:ok, %{"places" => [%{"id" => _} | _]}} = result
  end

  test "LP2 autocomplete then place_details in one session" do
    token = Places.new_session_token()
    autocomplete = Places.autocomplete(@autocomplete_input, session_token: token)
    place_id = prediction_place_id(autocomplete)
    details = place_id && Places.place_details(place_id, session_token: token)

    report(:lp2_autocomplete_session, %{
      autocomplete: autocomplete_facts(autocomplete),
      details: keys_facts(details)
    })

    assert {:ok, _body} = autocomplete
    assert {:ok, _body} = details
  end

  test "LP3 nearby_search returns places" do
    result = Places.nearby_search(@palace, 200, max_result_count: 1)

    report(:lp3_nearby_search, places_facts(result))
    assert {:ok, %{"places" => [_ | _]}} = result
  end

  @tag skip: @photos_skip
  test "LP4 photo names are accepted by photo_media" do
    place_id = place_id!()
    details = Places.place_details(place_id, fields: ["photos"])
    photo_name = first_photo_name(details)
    media = photo_name && Places.photo_media(photo_name, max_width_px: 100)

    report(:lp4_photos, %{
      details: keys_facts(details),
      photo_name: photo_name_facts(photo_name, place_id),
      media: media_facts(media)
    })

    assert {:ok, %{"photoUri" => _}} = media
  end

  test "LP5 text_search without results" do
    result = Places.text_search("zzzqqqxxx-no-such-place")

    report(:lp5_no_results, keys_facts(result))
    assert {:ok, _body} = result
  end

  test "LG1 geocode with components only" do
    result = Geocoding.geocode(nil, components: [country: "PL"])

    report(:lg1_geocode_components, status_facts(result))
    assert {:ok, _body} = result
  end

  test "LG2 reverse_geocode" do
    result = Geocoding.reverse_geocode(@warsaw)

    report(:lg2_reverse_geocode, status_facts(result))
    assert {:ok, %{"status" => "OK"}} = result
  end

  test "LG3 geocode_place with a Places (New) ID" do
    result = Geocoding.geocode_place(place_id!())

    report(:lg3_geocode_place, status_facts(result))
    assert {:ok, _body} = result
  end

  test "LE1 elevation for one point" do
    result = Elevation.elevation([@warsaw])

    report(:le1_elevation, elevation_facts(result))
    assert {:ok, %{"status" => "OK"}} = result
  end

  test "LE2 elevation_along_path with two samples" do
    result = Elevation.elevation_along_path([@warsaw, @palace], 2)

    report(:le2_elevation_along_path, elevation_facts(result))
    assert {:ok, %{"status" => "OK"}} = result
  end

  test "LT1 time_zone for Warsaw" do
    result = TimeZone.time_zone(@warsaw, timestamp: 1_700_000_000)

    report(:lt1_time_zone, time_zone_facts(result))
    assert {:ok, %{"timeZoneId" => "Europe/Warsaw"}} = result
  end

  test "LX1 Places with an invalid key" do
    TestEnv.put_env(:api_key, "INVALID")

    {:ok, built} = Places.Request.text_search(@place_query, [])

    raw =
      HTTP.request(:places, built.method, built.path,
        query: built.query,
        body: built.body,
        field_mask: built.field_mask
      )

    result = ResponseErrors.json_object(raw)

    report(:lx1_places_invalid_key, Map.put(raw_error_facts(raw), :result, keys_facts(result)))
    assert {:error, %Error{}} = result
  end

  test "LX2 Time Zone with an invalid key" do
    TestEnv.put_env(:api_key, "INVALID")

    {:ok, built} = TimeZone.Request.time_zone(@warsaw, timestamp: 1_700_000_000)
    raw = HTTP.get(built.path, built.params)
    result = StatusResponse.classify(raw)

    report(:lx2_time_zone_invalid_key, Map.put(raw_error_facts(raw), :result, keys_facts(result)))
    assert {:error, %Error{}} = result
  end

  defp place_id! do
    assert {:ok, %{"places" => [%{"id" => place_id} | _]}} = Places.text_search(@place_query)
    place_id
  end

  defp text_search_facts({:ok, %{"places" => [place | _] = places} = body}),
    do: %{
      body_keys: body |> Map.keys() |> Enum.sort(),
      places: length(places),
      first_id: place["id"],
      id_accepted_by_place_details:
        match?({:ok, _built}, Places.Request.place_details(place["id"], [])),
      next_page_token: Map.has_key?(body, "nextPageToken")
    }

  defp text_search_facts(result), do: keys_facts(result)

  defp prediction_place_id({:ok, %{"suggestions" => suggestions}}) when is_list(suggestions),
    do: Enum.find_value(suggestions, &get_in(&1, ["placePrediction", "placeId"]))

  defp prediction_place_id(_result), do: nil

  defp autocomplete_facts({:ok, %{"suggestions" => [suggestion | _] = suggestions} = body}),
    do: %{
      body_keys: body |> Map.keys() |> Enum.sort(),
      suggestions: length(suggestions),
      suggestion_keys: suggestion |> Map.keys() |> Enum.sort(),
      place_prediction_keys: sorted_keys(suggestion["placePrediction"])
    }

  defp autocomplete_facts(result), do: keys_facts(result)

  defp places_facts({:ok, %{"places" => [place | _] = places}}),
    do: %{places: length(places), place_keys: sorted_keys(place)}

  defp places_facts(result), do: keys_facts(result)

  defp first_photo_name({:ok, %{"photos" => [%{"name" => name} | _]}}), do: name
  defp first_photo_name(_result), do: nil

  defp photo_name_facts(nil, _place_id), do: :no_photo

  defp photo_name_facts(name, place_id),
    do: %{
      accepted_by_photo_media:
        match?({:ok, _built}, Places.Request.photo_media(name, max_width_px: 100)),
      starts_with_place: String.starts_with?(name, "places/" <> place_id <> "/photos/"),
      segments: name |> String.split("/") |> length(),
      unexpected_chars:
        name |> String.graphemes() |> Enum.reject(&(&1 =~ @photo_name_char)) |> Enum.uniq()
    }

  defp media_facts({:ok, body}),
    do: %{body_keys: sorted_keys(body), photo_uri: is_binary(body["photoUri"])}

  defp media_facts(result), do: keys_facts(result)

  defp status_facts({:ok, body}),
    do: %{status: body["status"], results: length(body["results"] || [])}

  defp status_facts(result), do: keys_facts(result)

  defp elevation_facts({:ok, %{"results" => results} = body}),
    do: %{
      status: body["status"],
      results: length(results),
      resolution_present: Enum.all?(results, &Map.has_key?(&1, "resolution"))
    }

  defp elevation_facts(result), do: keys_facts(result)

  defp time_zone_facts({:ok, body}),
    do: %{status: body["status"], time_zone_id: body["timeZoneId"]}

  defp time_zone_facts(result), do: keys_facts(result)

  defp raw_error_facts({:ok, status, body}) do
    decoded = JSON.decode(body)

    %{
      http_status: status,
      body_shape: body_shape(decoded),
      body_keys: decoded_keys(decoded),
      error_keys: decoded |> error_object() |> sorted_keys()
    }
  end

  defp raw_error_facts({:error, reason}), do: %{transport_error: reason}

  defp decoded_keys({:ok, decoded}) when is_map(decoded), do: sorted_keys(decoded)
  defp decoded_keys(_decoded), do: nil

  defp error_object({:ok, %{"error" => error}}) when is_map(error), do: error
  defp error_object({:ok, [%{"error" => error} | _]}) when is_map(error), do: error
  defp error_object(_decoded), do: nil

  defp keys_facts(nil), do: :not_sent
  defp keys_facts({:ok, body}), do: %{empty_object: body == %{}, body_keys: sorted_keys(body)}

  defp keys_facts({:error, error}) do
    summary = error_summary(error, :with_message)
    redacted = String.replace(summary.message, [@place_query, @autocomplete_input], "<query>")
    %{error: %{summary | message: redacted}}
  end

  defp sorted_keys(map) when is_map(map), do: map |> Map.keys() |> Enum.sort()
  defp sorted_keys(_other), do: nil
end
