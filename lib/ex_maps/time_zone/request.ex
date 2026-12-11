defmodule ExMaps.TimeZone.Request do
  @moduledoc false

  alias ExMaps.{Error, Input}

  @type t :: %{path: String.t(), params: [{String.t(), String.t()}]}

  @path "/maps/api/timezone/json"
  @keys [:timestamp, :language]

  @doc """
  Builds a time zone request for a `{latitude, longitude}` pair and the options `:timestamp`
  (a `DateTime` or Unix seconds of at least 0, defaulting to now) and `:language`.

  Parameters are `location`, `timestamp`, then `language`, never contain the API key and are
  not URL-encoded.
  """
  @spec time_zone(term(), term()) :: {:ok, t()} | {:error, Error.t()}
  def time_zone(location, opts) do
    with :ok <- Input.check_options(opts, @keys),
         {:ok, location} <-
           location |> Input.lat_lng() |> or_error({:invalid_request, :expected_location}),
         {:ok, timestamp} <- timestamp(opts),
         {:ok, language_params} <- language_params(opts) do
      {:ok,
       %{
         path: @path,
         params: [
           {"location", lat_lng_param(location)},
           {"timestamp", timestamp} | language_params
         ]
       }}
    end
  end

  defp timestamp(opts) do
    opts
    |> Keyword.get_lazy(:timestamp, fn -> System.os_time(:second) end)
    |> unix_seconds()
    |> or_error({:invalid_option, :timestamp})
  end

  defp unix_seconds(%DateTime{} = date_time),
    do: date_time |> DateTime.to_unix() |> unix_seconds()

  defp unix_seconds(seconds) when is_integer(seconds) and seconds >= 0,
    do: {:ok, Integer.to_string(seconds)}

  defp unix_seconds(_timestamp), do: :error

  defp language_params(opts) do
    case Keyword.fetch(opts, :language) do
      {:ok, language} -> language |> language_param() |> or_error({:invalid_option, :language})
      :error -> {:ok, []}
    end
  end

  defp language_param(language) do
    with {:ok, text} <- Input.text(language), do: {:ok, [{"language", text}]}
  end

  defp lat_lng_param({lat, lng}), do: Input.format_number(lat) <> "," <> Input.format_number(lng)

  defp or_error(:error, details), do: Input.error(details)
  defp or_error(result, _details), do: result
end
