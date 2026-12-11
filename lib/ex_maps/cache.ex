defmodule ExMaps.Cache do
  @moduledoc """
  Local Nebulex cache for successful legacy responses, used only when
  `config :ex_maps, :cache, enabled: true` (see `ExMaps.Worker`).

  `init/1` adds `gc_interval: :timer.hours(1)` and `max_size: 10_000` unless
  `config :ex_maps, ExMaps.Cache` sets them, so entries are bounded even without host config.
  """
  use Nebulex.Cache,
    otp_app: :ex_maps,
    adapter: Nebulex.Adapters.Local

  @defaults [gc_interval: :timer.hours(1), max_size: 10_000]

  @impl Nebulex.Cache
  def init(config), do: {:ok, Keyword.merge(@defaults, config)}
end
