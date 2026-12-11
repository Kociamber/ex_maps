defmodule ExMaps.Executor do
  @moduledoc """
  Runs one function per item in supervised tasks started from the calling process.

  Tasks run under `ExMaps.TaskSupervisor` and are not linked to the caller, so a crashing
  item cannot take the caller down. Results keep the input order. When the caller exits,
  its running tasks are killed and no further items are started.

  Options (per call, falling back to `config :ex_maps, ...`):

    * `:max_concurrency` - items running at the same time within one call, default `10`
    * `:timeout` - milliseconds one item may run before it is killed, default `15_000`

  Both must be positive integers. Other keys are ignored.

  | Item outcome | Element |
  |---|---|
  | `fun` returns `result` | `result` |
  | runs longer than `:timeout` | `{:error, :timeout}` |
  | raises or exits | `{:error, :worker_crashed}` |
  | invalid `:max_concurrency` or `:timeout` | `{:error, {:invalid_option, key}}` for every item, `fun` is never called |
  """

  @defaults [max_concurrency: 10, timeout: 15_000]

  @type error ::
          {:error, :timeout | :worker_crashed | {:invalid_option, :max_concurrency | :timeout}}

  @doc """
  Applies `fun` to every item concurrently and returns the results in input order.

  ## Examples

      iex> ExMaps.Executor.run([1, 2], &(&1 * 10), max_concurrency: 2)
      [10, 20]

      iex> ExMaps.Executor.run([1, 2], &(&1 * 10), timeout: 0)
      [{:error, {:invalid_option, :timeout}}, {:error, {:invalid_option, :timeout}}]

  """
  @spec run([item], (item -> result), keyword()) :: [result | error()]
        when item: term(), result: term()
  def run(items, fun, opts) when is_list(items) and is_function(fun, 1) and is_list(opts) do
    case stream_options(opts) do
      {:ok, options} ->
        Task.Supervisor.async_stream_nolink(ExMaps.TaskSupervisor, items, fun, options)
        |> Enum.map(&to_result/1)

      {:error, _reason} = error ->
        Enum.map(items, fn _item -> error end)
    end
  end

  defp stream_options(opts) do
    with {:ok, max_concurrency} <- positive_integer_option(:max_concurrency, opts),
         {:ok, timeout} <- positive_integer_option(:timeout, opts) do
      {:ok,
       [
         max_concurrency: max_concurrency,
         timeout: timeout,
         on_timeout: :kill_task,
         ordered: true
       ]}
    end
  end

  defp positive_integer_option(key, opts) do
    case Keyword.get_lazy(opts, key, fn -> configured(key) end) do
      value when is_integer(value) and value > 0 -> {:ok, value}
      _invalid -> {:error, {:invalid_option, key}}
    end
  end

  defp configured(key), do: Application.get_env(:ex_maps, key, Keyword.fetch!(@defaults, key))

  defp to_result({:ok, result}), do: result
  defp to_result({:exit, :timeout}), do: {:error, :timeout}
  defp to_result({:exit, _reason}), do: {:error, :worker_crashed}
end
