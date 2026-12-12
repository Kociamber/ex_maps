defmodule ExMaps.TestEnv do
  @moduledoc """
  Sets `config :ex_maps` keys for one test.

  Tests using it must not be `async: true`.
  """
  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc """
  Sets `config :ex_maps, key` to `value` and restores the previous value (or deletes the key)
  on test exit.
  """
  @spec put_env(atom(), term()) :: :ok
  def put_env(key, value) do
    previous = Application.fetch_env(:ex_maps, key)
    Application.put_env(:ex_maps, key, value)
    on_exit(fn -> restore_env(key, previous) end)
  end

  defp restore_env(key, {:ok, value}), do: Application.put_env(:ex_maps, key, value)
  defp restore_env(key, :error), do: Application.delete_env(:ex_maps, key)
end
