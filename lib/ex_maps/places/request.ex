defmodule ExMaps.Places.Request do
  @moduledoc false

  alias ExMaps.{Error, Input}

  @type t :: %{
          method: :get | :post,
          path: String.t(),
          query: [{String.t(), String.t()}],
          body: %{String.t() => term()} | nil,
          field_mask: String.t() | nil
        }

  @text_search_path "/v1/places:searchText"
  @nearby_search_path "/v1/places:searchNearby"
  @autocomplete_path "/v1/places:autocomplete"

  @text_search_mask "places.id,nextPageToken"
  @nearby_search_mask "places.id,places.displayName,places.formattedAddress,places.location"
  @place_details_mask "id,formattedAddress,location"

  @text_search_options [
    included_type: :text,
    strict_type_filtering: :boolean,
    include_pure_service_area_businesses: :boolean,
    open_now: :boolean,
    language_code: :text,
    region_code: :text,
    location_bias: :area,
    location_restriction: :rectangle,
    min_rating: :rating,
    price_levels: :price_levels,
    rank_preference: {:enum, [:relevance, :distance]},
    page_size: {:integer, 1..20},
    page_token: :text,
    fields: :fields
  ]

  @nearby_search_options [
    included_types: {:texts, 50},
    excluded_types: {:texts, 50},
    included_primary_types: {:texts, 50},
    excluded_primary_types: {:texts, 50},
    max_result_count: {:integer, 1..20},
    rank_preference: {:enum, [:popularity, :distance]},
    language_code: :text,
    region_code: :text,
    fields: :fields
  ]

  @place_details_options [
    language_code: :text,
    region_code: :text,
    session_token: :text,
    fields: :fields
  ]

  @autocomplete_options [
    session_token: :text,
    included_primary_types: {:texts, 5},
    include_query_predictions: :boolean,
    include_pure_service_area_businesses: :boolean,
    included_region_codes: {:texts, 15},
    input_offset: :non_neg_integer,
    language_code: :text,
    region_code: :text,
    location_bias: :area,
    location_restriction: :area,
    origin: :lat_lng,
    fields: :fields
  ]

  @photo_media_options [
    max_width_px: {:integer, 1..4800},
    max_height_px: {:integer, 1..4800}
  ]

  @price_levels [:inexpensive, :moderate, :expensive, :very_expensive]

  @place_id ~r/\A[A-Za-z0-9_-]+\z/
  @photo_name ~r/\Aplaces\/[A-Za-z0-9_-]+\/photos\/[A-Za-z0-9_-]+\z/

  @doc """
  Builds a Text Search (New) request for a non-empty `text_query`.

  The default field mask is `places.id,nextPageToken` (IDs Only); `:fields` replaces it.
  `:location_restriction` takes a rectangle only and cannot be combined with `:location_bias`.
  """
  @spec text_search(term(), term()) :: {:ok, t()} | {:error, Error.t()}
  def text_search(text_query, opts) do
    with :ok <- Input.check_options(opts, Keyword.keys(@text_search_options)),
         {:ok, text_query} <-
           text_query |> Input.text() |> or_error({:invalid_request, :expected_text}),
         {:ok, values} <- option_values(opts, @text_search_options),
         :ok <- check_location_conflict(opts) do
      {:ok,
       %{
         method: :post,
         path: @text_search_path,
         query: [],
         body: values |> body() |> Map.put("textQuery", text_query),
         field_mask: field_mask(values, @text_search_mask)
       }}
    end
  end

  @doc """
  Builds a Nearby Search (New) request for a circle of `radius` metres (above 0, at most
  50000) around a `{latitude, longitude}` pair.

  The default field mask is
  `places.id,places.displayName,places.formattedAddress,places.location` (Pro, the only tier).
  """
  @spec nearby_search(term(), term(), term()) :: {:ok, t()} | {:error, Error.t()}
  def nearby_search(location, radius, opts) do
    with :ok <- Input.check_options(opts, Keyword.keys(@nearby_search_options)),
         {:ok, center} <-
           location |> Input.lat_lng() |> or_error({:invalid_request, :expected_location}),
         {:ok, radius} <-
           radius |> nearby_radius() |> or_error({:invalid_request, :invalid_radius}),
         {:ok, values} <- option_values(opts, @nearby_search_options) do
      {:ok,
       %{
         method: :post,
         path: @nearby_search_path,
         query: [],
         body:
           values
           |> body()
           |> Map.put("locationRestriction", %{"circle" => circle_json(center, radius)}),
         field_mask: field_mask(values, @nearby_search_mask)
       }}
    end
  end

  @doc """
  Builds a Place Details (New) request for a bare place ID (letters, digits, `_` and `-`).

  The query holds `languageCode`, `regionCode` and `sessionToken` in that order. The default
  field mask is `id,formattedAddress,location` (Essentials).
  """
  @spec place_details(term(), term()) :: {:ok, t()} | {:error, Error.t()}
  def place_details(place_id, opts) do
    with :ok <- Input.check_options(opts, Keyword.keys(@place_details_options)),
         {:ok, place_id} <-
           place_id |> match(@place_id) |> or_error({:invalid_request, :expected_place_id}),
         {:ok, values} <- option_values(opts, @place_details_options) do
      {:ok,
       %{
         method: :get,
         path: "/v1/places/" <> place_id,
         query: query(values),
         body: nil,
         field_mask: field_mask(values, @place_details_mask)
       }}
    end
  end

  @doc """
  Builds an Autocomplete (New) request for a non-empty `input`.

  No field mask is sent unless `:fields` is given. `:location_bias` and
  `:location_restriction` take a circle or a rectangle and cannot be combined.
  """
  @spec autocomplete(term(), term()) :: {:ok, t()} | {:error, Error.t()}
  def autocomplete(input, opts) do
    with :ok <- Input.check_options(opts, Keyword.keys(@autocomplete_options)),
         {:ok, input} <- input |> Input.text() |> or_error({:invalid_request, :expected_text}),
         {:ok, values} <- option_values(opts, @autocomplete_options),
         :ok <- check_location_conflict(opts) do
      {:ok,
       %{
         method: :post,
         path: @autocomplete_path,
         query: [],
         body: values |> body() |> Map.put("input", input),
         field_mask: field_mask(values, nil)
       }}
    end
  end

  @doc """
  Builds a Place Photos (New) request for a photo name `places/PLACE_ID/photos/REFERENCE`.

  At least one of `:max_width_px` and `:max_height_px` (1..4800) is required.
  `skipHttpRedirect=true` is always sent, so Google answers with JSON instead of a redirect.
  """
  @spec photo_media(term(), term()) :: {:ok, t()} | {:error, Error.t()}
  def photo_media(photo_name, opts) do
    with :ok <- Input.check_options(opts, Keyword.keys(@photo_media_options)),
         {:ok, photo_name} <-
           photo_name |> match(@photo_name) |> or_error({:invalid_request, :expected_photo_name}),
         {:ok, values} <- option_values(opts, @photo_media_options),
         :ok <- check_photo_size(values) do
      {:ok,
       %{
         method: :get,
         path: "/v1/" <> photo_name <> "/media",
         query: query(values) ++ [{"skipHttpRedirect", "true"}],
         body: nil,
         field_mask: nil
       }}
    end
  end

  @doc """
  Returns a random UUIDv4 string for use as an Autocomplete session token.
  """
  @spec new_session_token() :: String.t()
  def new_session_token do
    <<a::48, _version::4, b::12, _variant::2, c::62>> = :crypto.strong_rand_bytes(16)

    <<p1::binary-8, p2::binary-4, p3::binary-4, p4::binary-4, p5::binary-12>> =
      Base.encode16(<<a::48, 4::4, b::12, 2::2, c::62>>, case: :lower)

    Enum.join([p1, p2, p3, p4, p5], "-")
  end

  defp option_values(opts, spec) do
    spec
    |> Enum.filter(fn {key, _kind} -> Keyword.has_key?(opts, key) end)
    |> collect(&option_value(&1, opts))
  end

  defp option_value({key, kind}, opts) do
    with {:ok, json} <-
           kind |> value_json(Keyword.fetch!(opts, key)) |> or_error({:invalid_option, key}),
         do: {:ok, {key, json}}
  end

  defp value_json(:text, value), do: Input.text(value)
  defp value_json(:boolean, value) when is_boolean(value), do: {:ok, value}

  defp value_json({:integer, range}, value) when is_integer(value) do
    if value in range, do: {:ok, value}, else: :error
  end

  defp value_json(:non_neg_integer, value) when is_integer(value) and value >= 0,
    do: {:ok, value}

  defp value_json({:enum, allowed}, value) do
    if value in allowed, do: {:ok, enum_json(value)}, else: :error
  end

  defp value_json(:rating, value) when is_number(value) and value >= 0 and value <= 5 do
    if value * 2 == trunc(value * 2), do: {:ok, value * 1.0}, else: :error
  end

  defp value_json(:price_levels, [_ | _] = levels),
    do: collect(levels, &price_level_json/1)

  defp value_json({:texts, max}, [_ | _] = texts) do
    if length(texts) <= max, do: collect(texts, &Input.text/1), else: :error
  end

  defp value_json(:area, {:circle, center, radius})
       when is_number(radius) and radius >= 0 and radius <= 50_000 do
    with {:ok, center} <- point(center), do: {:ok, %{"circle" => circle_json(center, radius)}}
  end

  defp value_json(:area, area), do: value_json(:rectangle, area)

  defp value_json(:rectangle, {:rectangle, low, high}) do
    with {:ok, low} <- point(low),
         {:ok, high} <- point(high),
         do: {:ok, %{"rectangle" => %{"low" => lat_lng_json(low), "high" => lat_lng_json(high)}}}
  end

  defp value_json(:lat_lng, value) do
    with {:ok, point} <- point(value), do: {:ok, lat_lng_json(point)}
  end

  defp value_json(:fields, fields), do: Input.field_mask(fields)
  defp value_json(_kind, _value), do: :error

  defp price_level_json(level) when level in @price_levels,
    do: {:ok, "PRICE_LEVEL_" <> enum_json(level)}

  defp price_level_json(_level), do: :error

  defp enum_json(value), do: value |> Atom.to_string() |> String.upcase()

  defp point(lat_lng) do
    case Input.lat_lng(lat_lng) do
      {:ok, point} -> {:ok, point}
      _error -> :error
    end
  end

  defp nearby_radius(radius) when is_number(radius) and radius > 0 and radius <= 50_000,
    do: {:ok, radius}

  defp nearby_radius(_radius), do: :error

  defp circle_json(center, radius),
    do: %{"center" => lat_lng_json(center), "radius" => radius * 1.0}

  defp lat_lng_json({lat, lng}), do: %{"latitude" => lat, "longitude" => lng}

  defp match(value, regex) when is_binary(value) do
    if value =~ regex, do: {:ok, value}, else: :error
  end

  defp match(_value, _regex), do: :error

  defp check_location_conflict(opts) do
    if Keyword.has_key?(opts, :location_bias) and Keyword.has_key?(opts, :location_restriction),
      do:
        Input.error(
          {:incompatible_option, :location_restriction},
          "location_restriction cannot be combined with location_bias"
        ),
      else: :ok
  end

  defp check_photo_size([]), do: Input.error({:invalid_request, :expected_photo_size})
  defp check_photo_size(_values), do: :ok

  defp body(values),
    do: for({key, json} <- values, key != :fields, into: %{}, do: {json_key(key), json})

  defp query(values),
    do: for({key, value} <- values, key != :fields, do: {json_key(key), to_string(value)})

  defp field_mask(values, default), do: Keyword.get(values, :fields, default)

  defp json_key(key) do
    [first | rest] = key |> Atom.to_string() |> String.split("_")
    first <> Enum.map_join(rest, &String.capitalize/1)
  end

  defp or_error(:error, details), do: Input.error(details)
  defp or_error(result, _details), do: result

  defp collect(items, fun), do: collect(items, fun, [])

  defp collect([], _fun, acc), do: {:ok, Enum.reverse(acc)}

  defp collect([item | items], fun, acc) do
    case fun.(item) do
      {:ok, value} -> collect(items, fun, [value | acc])
      error -> error
    end
  end

  defp collect(_improper_tail, _fun, _acc), do: :error
end
