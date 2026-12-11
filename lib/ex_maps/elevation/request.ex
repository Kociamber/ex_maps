defmodule ExMaps.Elevation.Request do
  @moduledoc false

  alias ExMaps.{Error, Input}

  @type t :: %{path: String.t(), params: [{String.t(), String.t()}]}

  @path "/maps/api/elevation/json"
  @max_points 512
  @polyline ~r/\A[\x3F-\x7E]+\z/

  @doc """
  Builds an elevation request for a non-empty list of at most 512 `{latitude, longitude}`
  pairs, or `{:polyline, encoded}`, sent as `locations`.

  The builder takes no options (`:timeout` is removed before it runs). Parameters never
  contain the API key and are not URL-encoded.
  """
  @spec elevation(term(), term()) :: {:ok, t()} | {:error, Error.t()}
  def elevation(locations, opts) do
    with :ok <- Input.check_options(opts, []),
         {:ok, locations} <-
           locations |> points(1) |> or_error({:invalid_request, :expected_locations}),
         :ok <- check_count(locations) do
      {:ok, %{path: @path, params: [{"locations", points_param(locations)}]}}
    end
  end

  @doc """
  Builds an elevation request along a path of at least 2 `{latitude, longitude}` pairs, or
  `{:polyline, encoded}`, sampled at `samples` (an integer within 1..512) equidistant points.
  """
  @spec elevation_along_path(term(), term(), term()) :: {:ok, t()} | {:error, Error.t()}
  def elevation_along_path(path, samples, opts) do
    with :ok <- Input.check_options(opts, []),
         {:ok, path} <- path |> points(2) |> or_error({:invalid_request, :expected_path}),
         {:ok, samples} <- samples(samples) do
      {:ok, %{path: @path, params: [{"path", points_param(path)}, {"samples", samples}]}}
    end
  end

  defp points({:polyline, encoded}, _min_count) do
    if polyline?(encoded), do: {:ok, {:polyline, encoded}}, else: :error
  end

  defp points(points, min_count) when is_list(points) do
    with {:ok, points} <- collect(points, &Input.lat_lng/1) do
      if length(points) >= min_count, do: {:ok, points}, else: :error
    end
  end

  defp points(_points, _min_count), do: :error

  defp polyline?(encoded), do: is_binary(encoded) and encoded =~ @polyline

  defp check_count({:polyline, _encoded}), do: :ok
  defp check_count(points) when length(points) <= @max_points, do: :ok
  defp check_count(_points), do: Input.error({:limit_exceeded, :locations})

  defp samples(samples) when is_integer(samples) and samples in 1..@max_points,
    do: {:ok, Integer.to_string(samples)}

  defp samples(_samples), do: Input.error({:invalid_request, :invalid_samples})

  defp points_param({:polyline, encoded}), do: "enc:" <> encoded
  defp points_param(points), do: Enum.map_join(points, "|", &lat_lng_param/1)

  defp lat_lng_param({lat, lng}), do: Input.format_number(lat) <> "," <> Input.format_number(lng)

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
