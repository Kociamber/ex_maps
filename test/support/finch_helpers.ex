defmodule ExMaps.FinchHelpers do
  @moduledoc """
  Restarts the `ExMaps.Finch` pool with test configuration, for tests of pool sizes and
  connect timeouts that `ExMaps.Application` reads only when the pool starts.

  Tests using it must not be `async: true`.
  """
  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc """
  Sets each `config :ex_maps` key in `env`, then restarts the `ExMaps.Finch` child of
  `ExMaps.Supervisor`. On test exit the previous values are restored and the pool is
  restarted again.
  """
  @spec restart_finch(keyword()) :: :ok
  def restart_finch(env) do
    previous = for {key, _value} <- env, do: {key, Application.fetch_env(:ex_maps, key)}

    on_exit(fn ->
      Enum.each(previous, &restore_env/1)
      restart_child()
    end)

    Enum.each(env, fn {key, value} -> Application.put_env(:ex_maps, key, value) end)
    restart_child()
  end

  defp restore_env({key, {:ok, value}}), do: Application.put_env(:ex_maps, key, value)
  defp restore_env({key, :error}), do: Application.delete_env(:ex_maps, key)

  defp restart_child do
    :ok = Supervisor.terminate_child(ExMaps.Supervisor, ExMaps.Finch)
    :ok = Supervisor.delete_child(ExMaps.Supervisor, ExMaps.Finch)

    {:ok, _pid} =
      Supervisor.start_child(ExMaps.Supervisor, {Finch, ExMaps.Application.finch_options()})

    :ok
  end
end
