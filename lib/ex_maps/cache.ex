defmodule ExMaps.Cache do
  @moduledoc """
  Local Nebulex cache for successful (`"status" => "OK"`) responses, used only when
  `config :ex_maps, :cache, enabled: true`. The cache is started with the `:ex_maps`
  application whether or not it is enabled.

  Entries are bounded even without host config: `init/1` adds `gc_interval: :timer.hours(1)`
  and `max_size: 10_000` (both Nebulex local adapter options) unless the host sets them:

      config :ex_maps, ExMaps.Cache, gc_interval: :timer.minutes(30), max_size: 1_000

  Entries can be removed with the Nebulex functions of this module, for example
  `ExMaps.Cache.delete_all()`.
  """
  use Nebulex.Cache,
    otp_app: :ex_maps,
    adapter: Nebulex.Adapters.Local

  @defaults [gc_interval: :timer.hours(1), max_size: 10_000]

  @impl Nebulex.Cache
  def init(config), do: {:ok, Keyword.merge(@defaults, config)}
end
