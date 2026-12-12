defmodule ExMaps.LiveCase do
  @moduledoc """
  Shared setup and reporting for the live tests in `test/live`.

  `setup_all` fails before any request is sent when `MAPS_API_KEY` is missing or empty. Otherwise
  it puts that key in `config :ex_maps, :api_key`, deletes the `:legacy_base_url`,
  `:routes_base_url` and `:places_base_url` overrides from `test/test_helper.exs` so requests go
  to Google, and restores every value when the module finishes.

  Each live test prints one `S10:` line with `report/2`. Reported facts never contain the API
  key, addresses, Google Cloud project numbers or full response bodies.
  """
  use ExUnit.CaseTemplate

  alias ExMaps.Error

  @base_url_keys [:legacy_base_url, :routes_base_url, :places_base_url]
  @detail_keys ["@type", "reason", "domain", "fieldViolations", "geocoder_status"]

  using do
    quote do
      import ExMaps.LiveCase, only: [report: 2, error_summary: 1, error_summary: 2, body_shape: 1]
    end
  end

  setup_all do
    api_key = live_api_key!()
    previous = Map.new([:api_key | @base_url_keys], &{&1, Application.fetch_env(:ex_maps, &1)})

    Application.put_env(:ex_maps, :api_key, api_key)
    Enum.each(@base_url_keys, &Application.delete_env(:ex_maps, &1))

    on_exit(fn -> Enum.each(previous, &restore_env/1) end)
  end

  @doc """
  Prints `finding` and `value` as one line labelled `S10:`.
  """
  @spec report(atom(), term()) :: :ok
  def report(finding, value),
    do: IO.puts("S10: " <> inspect(%{finding: finding, value: value}, width: :infinity))

  @doc """
  Returns the reason, statuses and a reduced `details` of `error`; with `:with_message` also
  Google's message, with every run of 6 or more digits (a Google Cloud project number) replaced
  by `<number>`. Use `:with_message` only where the message cannot contain an address.
  """
  @spec error_summary(Error.t(), :with_message | nil) :: map()
  def error_summary(%Error{} = error, with_message \\ nil) do
    summary = %{
      reason: error.reason,
      http_status: error.http_status,
      google_status: error.google_status,
      details: details_summary(error.details)
    }

    if with_message == :with_message,
      do: Map.put(summary, :message, String.replace(error.message, ~r/\d{6,}/, "<number>")),
      else: summary
  end

  @doc """
  Describes a `JSON.decode/1` result as `:object`, `:array_of_objects`, `:array`, `:other_json`
  or `:not_json`.
  """
  @spec body_shape({:ok, term()} | {:error, term()}) :: atom()
  def body_shape({:ok, decoded}) when is_map(decoded), do: :object

  def body_shape({:ok, decoded}) when is_list(decoded),
    do: if(Enum.all?(decoded, &is_map/1), do: :array_of_objects, else: :array)

  def body_shape({:ok, _decoded}), do: :other_json
  def body_shape({:error, _reason}), do: :not_json

  defp live_api_key! do
    case System.get_env("MAPS_API_KEY") do
      key when key in [nil, ""] ->
        flunk("MAPS_API_KEY is not set; export it to run the live tests (no request was sent)")

      key ->
        key
    end
  end

  defp restore_env({key, {:ok, value}}), do: Application.put_env(:ex_maps, key, value)
  defp restore_env({key, :error}), do: Application.delete_env(:ex_maps, key)

  defp details_summary(details) when is_list(details), do: Enum.map(details, &detail_summary/1)
  defp details_summary(details), do: details

  defp detail_summary(detail) when is_map(detail), do: Map.take(detail, @detail_keys)
  defp detail_summary(detail), do: detail
end
