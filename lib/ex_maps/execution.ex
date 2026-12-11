defmodule ExMaps.Execution do
  @moduledoc false

  alias ExMaps.{Error, Executor}

  @defaults %{timeout: 15_000, max_concurrency: 10}

  @type key :: :timeout | :max_concurrency

  @doc """
  Takes the execution options `keys` out of `opts`.

  Returns `{:ok, values, rest}` where `values` maps every key to its positive integer value, or
  `nil` when absent, and `rest` is `opts` without `keys`. When `opts` is not a keyword list it is
  returned as `rest` unchanged, so the request builder reports its shape. A key with any other
  value, or given more than once, is an `:invalid_input` error with `{:invalid_option, key}`.
  """
  @spec split(term(), [key()]) ::
          {:ok, %{key() => pos_integer() | nil}, term()} | {:error, Error.t()}
  def split(opts, keys) do
    if Keyword.keyword?(opts),
      do: Enum.reduce_while(keys, {:ok, %{}, opts}, &split_key/2),
      else: {:ok, Map.new(keys, &{&1, nil}), opts}
  end

  @doc """
  Returns the per-call `value` of `key`, else `config :ex_maps, key`, else the default
  (`:timeout` 15,000 ms, `:max_concurrency` 10).

  An invalid config value is an `:invalid_config` error with `{:invalid_config, key}`.
  """
  @spec resolve(key(), pos_integer() | nil) :: {:ok, pos_integer()} | {:error, Error.t()}
  def resolve(key, nil),
    do: :ex_maps |> Application.get_env(key, Map.fetch!(@defaults, key)) |> configured(key)

  def resolve(_key, value), do: {:ok, value}

  @doc """
  Applies `fun` to every item with `ExMaps.Executor.run/3` and returns the results in input
  order; an item that times out or crashes becomes a `:timeout` or `:worker_crashed` error.
  """
  @spec run([item], (item -> result), pos_integer(), pos_integer()) ::
          [result | {:error, Error.t()}]
        when item: term(), result: term()
  def run(items, fun, max_concurrency, timeout) do
    items
    |> Executor.run(fun, max_concurrency: max_concurrency, timeout: timeout)
    |> Enum.map(&item_result(&1, timeout))
  end

  defp split_key(key, {:ok, values, opts}) do
    case key_value(key, Keyword.get_values(opts, key)) do
      {:ok, value} -> {:cont, {:ok, Map.put(values, key, value), Keyword.delete(opts, key)}}
      error -> {:halt, error}
    end
  end

  defp key_value(_key, []), do: {:ok, nil}
  defp key_value(_key, [value]) when is_integer(value) and value > 0, do: {:ok, value}

  defp key_value(key, [_value]),
    do: invalid_option(key, "invalid value for option #{inspect(key)}")

  defp key_value(key, _values),
    do: invalid_option(key, "option #{inspect(key)} is given more than once")

  defp invalid_option(key, message),
    do:
      {:error, %Error{reason: :invalid_input, details: {:invalid_option, key}, message: message}}

  defp configured(value, _key) when is_integer(value) and value > 0, do: {:ok, value}

  defp configured(_value, key),
    do:
      {:error,
       %Error{
         reason: :invalid_config,
         details: {:invalid_config, key},
         message: "config :ex_maps, #{inspect(key)} must be a positive integer"
       }}

  defp item_result({:error, :timeout}, timeout),
    do: {:error, %Error{reason: :timeout, message: "no response within #{timeout} ms"}}

  defp item_result({:error, :worker_crashed}, _timeout),
    do: {:error, %Error{reason: :worker_crashed, message: "the request process crashed"}}

  defp item_result(result, _timeout), do: result
end
