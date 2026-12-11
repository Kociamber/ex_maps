defmodule ExMaps.FakeGoogle do
  @moduledoc """
  Bypass helpers that stand in for the Google Maps legacy web services in tests.

  `setup_bypass/1` points `:legacy_base_url` at a fresh Bypass server and clears
  `ExMaps.Cache`, so tests using it must not be `async: true`.

      setup {ExMaps.FakeGoogle, :setup_bypass}

      test "returns the decoded body", %{bypass: bypass} do
        ExMaps.FakeGoogle.expect_json(bypass, 200, %{"status" => "OK"})
        assert [%{"status" => "OK"}] = ExMaps.get_directions([%{origin: "A", destination: "B"}])
        assert_received {:fake_google_request, %Plug.Conn{}}
      end
  """
  import ExUnit.Callbacks, only: [on_exit: 1]

  alias Plug.Conn

  @doc """
  Opens a Bypass server, routes legacy requests to it and restores the previous base URL on exit.
  """
  @spec setup_bypass(map()) :: {:ok, bypass: Bypass.t()}
  def setup_bypass(_context) do
    bypass = Bypass.open()
    previous_base_url = Application.get_env(:ex_maps, :legacy_base_url)
    Application.put_env(:ex_maps, :legacy_base_url, "http://127.0.0.1:#{bypass.port}")
    on_exit(fn -> Application.put_env(:ex_maps, :legacy_base_url, previous_base_url) end)
    ExMaps.Cache.delete_all()
    {:ok, bypass: bypass}
  end

  @doc """
  Expects exactly one request and answers it with `body` encoded as JSON.

  The received `Plug.Conn` (with `query_params` fetched) is sent to the calling process as
  `{:fake_google_request, conn}`.
  """
  @spec expect_json(Bypass.t(), pos_integer(), term()) :: :ok
  def expect_json(bypass, status, body) do
    test_pid = self()

    Bypass.expect_once(bypass, fn conn ->
      conn = Conn.fetch_query_params(conn)
      send(test_pid, {:fake_google_request, conn})
      json_response(conn, status, body)
    end)
  end

  @doc """
  Sends `body` encoded as JSON with the given status.
  """
  @spec json_response(Conn.t(), pos_integer(), term()) :: Conn.t()
  def json_response(conn, status, body) do
    conn
    |> Conn.put_resp_content_type("application/json")
    |> Conn.resp(status, Jason.encode!(body))
  end
end
