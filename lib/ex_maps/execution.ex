defmodule ExMaps.Execution do
  @moduledoc false

  alias ExMaps.{Error, Executor, Input}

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
  Runs one request: takes `:timeout` out of `opts` (see `split/2`), builds the request with
  `build_fun.(rest)`, resolves the timeout (see `resolve/2`) and calls `send_fun.(built)` in one
  supervised task, as `run/4` does.

  The first error wins, in that order, and `send_fun` is not called after an error.
  """
  @spec call(term(), (term() -> {:ok, built} | {:error, Error.t()}), (built -> result)) ::
          result | {:error, Error.t()}
        when built: term(), result: term()
  def call(opts, build_fun, send_fun) do
    with {:ok, %{timeout: timeout_option}, rest} <- split(opts, [:timeout]),
         {:ok, built} <- build_fun.(rest),
         {:ok, timeout} <- resolve(:timeout, timeout_option) do
      # The item is an atom so a crash report never prints the request; it lives in the closure.
      hd(run([:request], fn :request -> send_fun.(built) end, 1, timeout))
    end
  end

  @doc """
  Applies `fun` to every item with `ExMaps.Executor.run/4` and returns the results in input
  order; an item that times out or crashes becomes a `:timeout` or `:worker_crashed` error.
  """
  @spec run([item], (item -> result), pos_integer(), pos_integer()) ::
          [result | {:error, Error.t()}]
        when item: term(), result: term()
  def run(items, fun, max_concurrency, timeout) do
    items
    |> Executor.run(fun, max_concurrency, timeout)
    |> Enum.map(&item_result(&1, timeout))
  end

  @doc """
  Like `run/4`, but the tasks receive the positions of `items`, not the items, so a crash report
  never prints a request value.
  """
  @spec run_indexed([item], (item -> result), pos_integer(), pos_integer()) ::
          [result | {:error, Error.t()}]
        when item: term(), result: term()
  def run_indexed(items, fun, max_concurrency, timeout) do
    items_by_index = List.to_tuple(items)

    run(
      Enum.to_list(0..(tuple_size(items_by_index) - 1)//1),
      &fun.(elem(items_by_index, &1)),
      max_concurrency,
      timeout
    )
  end

  defp split_key(key, {:ok, values, opts}) do
    case key_value(key, Keyword.get_values(opts, key)) do
      {:ok, value} -> {:cont, {:ok, Map.put(values, key, value), Keyword.delete(opts, key)}}
      error -> {:halt, error}
    end
  end

  defp key_value(_key, []), do: {:ok, nil}
  defp key_value(_key, [value]) when is_integer(value) and value > 0, do: {:ok, value}

  defp key_value(key, [_value]), do: Input.error({:invalid_option, key})

  defp key_value(key, _values),
    do: Input.error({:invalid_option, key}, "option #{inspect(key)} is given more than once")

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
