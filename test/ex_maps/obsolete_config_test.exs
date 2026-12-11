defmodule ExMaps.ObsoleteConfigTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog, only: [capture_log: 1]

  alias ExMaps.FakeGoogle

  @directions %{origin: "A", destination: "B"}
  @path "/maps/api/directions/json"

  setup {FakeGoogle, :setup_bypass}

  test "O1: a leftover :cache config does not cache results", %{bypass: bypass} do
    put_env(:cache, enabled: true, ttl: 60_000)
    counter = start_supervised!({Agent, fn -> 0 end})

    Bypass.stub(bypass, "GET", @path, fn conn ->
      Agent.update(counter, &(&1 + 1))
      FakeGoogle.json_response(conn, 200, %{"status" => "OK"})
    end)

    assert ExMaps.get_directions([@directions]) == [{:ok, %{"status" => "OK"}}]
    assert ExMaps.get_directions([@directions]) == [{:ok, %{"status" => "OK"}}]
    assert Agent.get(counter, & &1) == 2
  end

  test "O2: a leftover :cache or ExMaps.Cache config logs one warning each, without values" do
    put_env(:cache, enabled: true)
    put_env(ExMaps.Cache, max_size: 123_456)

    log = capture_log(&ExMaps.Application.warn_obsolete_config/0)

    assert log =~ "config :ex_maps, :cache is ignored: ExMaps 2.0 has no response cache"
    assert log =~ "config :ex_maps, ExMaps.Cache is ignored: ExMaps 2.0 has no response cache"
    refute log =~ "enabled"
    refute log =~ "123456"
  end

  test "O3: no warning without a cache config" do
    assert Application.get_env(:ex_maps, :cache) == nil
    assert Application.get_env(:ex_maps, ExMaps.Cache) == nil
    assert capture_log(&ExMaps.Application.warn_obsolete_config/0) == ""
  end

  test "O4: ExMaps.Cache is gone" do
    refute Code.ensure_loaded?(ExMaps.Cache)
  end

  defp put_env(key, value) do
    previous = Application.fetch_env(:ex_maps, key)
    Application.put_env(:ex_maps, key, value)
    on_exit(fn -> restore_env(key, previous) end)
  end

  defp restore_env(key, {:ok, value}), do: Application.put_env(:ex_maps, key, value)
  defp restore_env(key, :error), do: Application.delete_env(:ex_maps, key)
end
