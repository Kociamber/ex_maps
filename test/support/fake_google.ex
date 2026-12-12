defmodule ExMaps.FakeGoogle do
  @moduledoc """
  Bypass helpers that stand in for the Google Maps legacy web services in tests.

  `setup_bypass/1` points `:legacy_base_url` at a fresh Bypass server, so tests using it must
  not be `async: true`.

      setup {ExMaps.FakeGoogle, :setup_bypass}

      test "returns the decoded body", %{bypass: bypass} do
        ExMaps.FakeGoogle.expect_json(bypass, 200, %{"status" => "OK"})
        assert [{:ok, %{"status" => "OK"}}] =
                 ExMaps.get_directions([%{origin: "A", destination: "B"}])
        assert_received {:fake_google_request, %Plug.Conn{}}
      end

  `setup_routes_bypass/1` and `expect_post/4` do the same for the Routes API via
  `:routes_base_url`, and `setup_places_bypass/1` and `expect_request/5` for the Places API via
  `:places_base_url`.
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
  Opens a Bypass server, routes Routes API requests to it and restores the previous base URL
  on exit.
  """
  @spec setup_routes_bypass(map()) :: {:ok, bypass: Bypass.t()}
  def setup_routes_bypass(_context) do
    bypass = Bypass.open()
    previous_base_url = Application.get_env(:ex_maps, :routes_base_url)
    Application.put_env(:ex_maps, :routes_base_url, "http://127.0.0.1:#{bypass.port}")
    on_exit(fn -> Application.put_env(:ex_maps, :routes_base_url, previous_base_url) end)
    {:ok, bypass: bypass}
  end

  @doc """
  Opens a Bypass server, routes Places API requests to it and restores the previous base URL
  on exit.
  """
  @spec setup_places_bypass(map()) :: {:ok, bypass: Bypass.t()}
  def setup_places_bypass(_context) do
    bypass = Bypass.open()
    previous_base_url = Application.get_env(:ex_maps, :places_base_url)
    Application.put_env(:ex_maps, :places_base_url, "http://127.0.0.1:#{bypass.port}")
    on_exit(fn -> Application.put_env(:ex_maps, :places_base_url, previous_base_url) end)
    {:ok, bypass: bypass}
  end

  @doc """
  Expects exactly one `method` request to `path` and answers it with `body` encoded as JSON.

  The received `Plug.Conn` (with `query_params` fetched) and the raw request body are sent to
  the calling process as `{:fake_google_request, conn, raw_body}`.
  """
  @spec expect_request(Bypass.t(), String.t(), String.t(), pos_integer(), term()) :: :ok
  def expect_request(bypass, method, path, status, body) do
    test_pid = self()

    Bypass.expect_once(bypass, method, path, fn conn ->
      {:ok, raw_body, conn} = Conn.read_body(conn)
      conn = Conn.fetch_query_params(conn)
      send(test_pid, {:fake_google_request, conn, raw_body})
      json_response(conn, status, body)
    end)
  end

  @doc """
  Expects exactly one POST to `path` and answers it with `body` encoded as JSON.

  The received `Plug.Conn` and the raw request body are sent to the calling process as
  `{:fake_google_post, conn, raw_body}`.
  """
  @spec expect_post(Bypass.t(), String.t(), pos_integer(), term()) :: :ok
  def expect_post(bypass, path, status, body) do
    test_pid = self()

    Bypass.expect_once(bypass, "POST", path, fn conn ->
      {:ok, raw_body, conn} = Conn.read_body(conn)
      send(test_pid, {:fake_google_post, conn, raw_body})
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
    |> Conn.resp(status, JSON.encode!(body))
  end
end
