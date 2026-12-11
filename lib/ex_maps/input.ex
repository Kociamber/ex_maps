defmodule ExMaps.Input do
  @moduledoc false

  alias ExMaps.Error

  @field_path ~r/\A[A-Za-z0-9_.*]+\z/
  @place_id ~r/\A[A-Za-z0-9_-]+\z/

  @doc """
  Checks that `opts` is a keyword list of `allowed` keys, each given at most once.

  The first failing check returns its `:invalid_input` error:
  `{:invalid_request, :expected_keyword_options}`, then `{:unknown_option, key}` for the first
  key not in `allowed`, then `{:invalid_option, key}` for the first repeated key.
  """
  @spec check_options(term(), [atom()]) :: :ok | {:error, Error.t()}
  def check_options(opts, allowed) do
    with :ok <- check_keyword(opts),
         :ok <- check_known(opts, allowed) do
      check_unique(opts)
    end
  end

  @doc """
  Returns `{:ok, {lat, lng}}` for numbers within -90..90 and -180..180.

  Numbers out of range are an `:invalid_input` error with
  `{:invalid_request, :invalid_coordinates}`; any other term is `:error`, so the caller reports
  its own shape error.
  """
  @spec lat_lng(term()) :: {:ok, {number(), number()}} | {:error, Error.t()} | :error
  def lat_lng({lat, lng} = lat_lng)
      when is_number(lat) and is_number(lng) and lat >= -90 and lat <= 90 and lng >= -180 and
             lng <= 180,
      do: {:ok, lat_lng}

  def lat_lng({lat, lng}) when is_number(lat) and is_number(lng),
    do: error({:invalid_request, :invalid_coordinates})

  def lat_lng(_lat_lng), do: :error

  @doc """
  Returns `{:ok, text}` for a non-empty UTF-8 binary, else `:error`.

  Other binaries are rejected because JSON encoding raises on them.
  """
  @spec text(term()) :: {:ok, String.t()} | :error
  def text(text) when is_binary(text) and text != "" do
    if String.valid?(text), do: {:ok, text}, else: :error
  end

  def text(_text), do: :error

  @doc """
  Returns `{:ok, place_id}` for a binary of letters, digits, `_` and `-`, else `:error`.
  """
  @spec place_id(term()) :: {:ok, String.t()} | :error
  def place_id(place_id) when is_binary(place_id) do
    if place_id =~ @place_id, do: {:ok, place_id}, else: :error
  end

  def place_id(_place_id), do: :error

  @doc """
  Joins a non-empty list of field paths (letters, digits, `_`, `.` and `*`) into a response
  field mask; anything else is `:error`.
  """
  @spec field_mask(term()) :: {:ok, String.t()} | :error
  def field_mask([_ | _] = fields), do: join_fields(fields, [])
  def field_mask(_fields), do: :error

  @doc """
  Formats a coordinate for a query parameter: integers as they are, floats with at most 7
  decimals, without trailing zeros and without a negative zero.
  """
  @spec format_number(number()) :: String.t()
  def format_number(number) when is_integer(number), do: Integer.to_string(number)

  def format_number(number) when is_float(number) do
    number
    |> :erlang.float_to_binary(decimals: 7)
    |> String.trim_trailing("0")
    |> String.trim_trailing(".")
    |> drop_negative_zero()
  end

  @doc """
  Formats a `{lat, lng}` pair as `"lat,lng"` with `format_number/1`.
  """
  @spec lat_lng_param({number(), number()}) :: String.t()
  def lat_lng_param({lat, lng}), do: format_number(lat) <> "," <> format_number(lng)

  @doc """
  Applies `fun` to each item of a list, returning `{:ok, values}` in order, the first result
  that is not `{:ok, value}`, or `:error` for an improper list or a non-list.
  """
  @spec collect(term(), (term() -> {:ok, value} | error)) :: {:ok, [value]} | error | :error
        when value: term(), error: term()
  def collect(items, fun), do: collect(items, fun, [])

  @doc """
  Turns a bare `:error` into an `:invalid_input` error with `details`; returns any other
  result as it is.
  """
  @spec or_error(result, Error.details()) :: result | {:error, Error.t()} when result: term()
  def or_error(:error, details), do: error(details)
  def or_error(result, _details), do: result

  @doc """
  An `:invalid_input` error with `details` and the standard message for them.
  """
  @spec error(Error.details()) :: {:error, Error.t()}
  def error(details), do: error(details, message(details))

  @doc """
  An `:invalid_input` error with `details` and `message`.
  """
  @spec error(Error.details(), String.t()) :: {:error, Error.t()}
  def error(details, message),
    do: {:error, %Error{reason: :invalid_input, details: details, message: message}}

  defp collect([], _fun, acc), do: {:ok, Enum.reverse(acc)}

  defp collect([item | items], fun, acc) do
    case fun.(item) do
      {:ok, value} -> collect(items, fun, [value | acc])
      error -> error
    end
  end

  defp collect(_improper_tail, _fun, _acc), do: :error

  defp check_keyword(opts) do
    if Keyword.keyword?(opts),
      do: :ok,
      else: error({:invalid_request, :expected_keyword_options})
  end

  defp check_known(opts, allowed) do
    case Enum.reject(Keyword.keys(opts), &(&1 in allowed)) do
      [] -> :ok
      [key | _keys] -> error({:unknown_option, key})
    end
  end

  defp check_unique(opts) do
    case first_duplicate(Keyword.keys(opts), %{}) do
      :none ->
        :ok

      {:duplicate, key} ->
        error({:invalid_option, key}, "option #{inspect(key)} is given more than once")
    end
  end

  defp first_duplicate([], _seen), do: :none

  defp first_duplicate([key | keys], seen) do
    if Map.has_key?(seen, key),
      do: {:duplicate, key},
      else: first_duplicate(keys, Map.put(seen, key, true))
  end

  defp join_fields([], fields), do: {:ok, fields |> Enum.reverse() |> Enum.join(",")}

  defp join_fields([field | rest], fields) when is_binary(field) do
    if field =~ @field_path, do: join_fields(rest, [field | fields]), else: :error
  end

  defp join_fields(_rest, _fields), do: :error

  defp drop_negative_zero("-0"), do: "0"
  defp drop_negative_zero(formatted), do: formatted

  defp message({:unknown_option, key}), do: "unknown option #{inspect(key)}"
  defp message({:invalid_option, key}), do: "invalid value for option #{inspect(key)}"

  defp message({:invalid_request, :expected_keyword_options}),
    do: "options must be a keyword list"

  defp message({:invalid_request, :expected_origin_and_destination}),
    do: "expected %{origin: waypoint, destination: waypoint}"

  defp message({:invalid_request, :expected_origins_and_destinations}),
    do: "expected %{origins: [waypoint, ...], destinations: [waypoint, ...]}"

  defp message({:invalid_request, :invalid_coordinates}),
    do: "latitude must be within -90..90 and longitude within -180..180"

  defp message({:invalid_request, :expected_address_or_components}),
    do: "expected a non-empty address string, or nil with the :components option"

  defp message({:invalid_request, :expected_location}),
    do: "expected a {latitude, longitude} pair of numbers"

  defp message({:invalid_request, :expected_place_id}),
    do: "expected a place ID of letters, digits, _ and -"

  defp message({:invalid_request, :expected_locations}),
    do: "expected a non-empty list of {latitude, longitude} pairs or {:polyline, encoded}"

  defp message({:invalid_request, :expected_path}),
    do: "expected a list of at least 2 {latitude, longitude} pairs or {:polyline, encoded}"

  defp message({:invalid_request, :invalid_samples}),
    do: "samples must be an integer within 1..512"

  defp message({:invalid_request, :expected_text}), do: "expected a non-empty string"

  defp message({:invalid_request, :expected_photo_name}),
    do: "expected a photo name places/PLACE_ID/photos/PHOTO_REFERENCE"

  defp message({:invalid_request, :expected_photo_size}),
    do: "expected max_width_px or max_height_px"

  defp message({:invalid_request, :invalid_radius}),
    do: "radius must be a number above 0 and at most 50000"

  defp message({:limit_exceeded, :locations}), do: "at most 512 locations"
end
