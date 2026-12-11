defmodule ExMaps.Executor do
  @moduledoc false

  @type error :: {:error, :timeout | :worker_crashed}

  @doc """
  Applies `fun` to every item concurrently and returns the results in input order.

  Tasks run under `ExMaps.TaskSupervisor` unlinked from the caller and are killed when the
  caller exits. At most `max_concurrency` items run at a time, each for at most `timeout`
  milliseconds. Both values are validated by the caller, see `ExMaps.Execution`.

  | Item outcome | Element |
  |---|---|
  | `fun` returns `result` | `result` |
  | runs longer than `timeout` | `{:error, :timeout}` |
  | raises or exits | `{:error, :worker_crashed}` |

  ## Examples

      iex> ExMaps.Executor.run([1, 2], &(&1 * 10), 2, 15_000)
      [10, 20]

  """
  @spec run([item], (item -> result), pos_integer(), pos_integer()) :: [result | error()]
        when item: term(), result: term()
  def run(items, fun, max_concurrency, timeout) when is_list(items) and is_function(fun, 1) do
    ExMaps.TaskSupervisor
    |> Task.Supervisor.async_stream_nolink(items, fun,
      max_concurrency: max_concurrency,
      timeout: timeout,
      on_timeout: :kill_task,
      ordered: true
    )
    |> Enum.map(&to_result/1)
  end

  defp to_result({:ok, result}), do: result
  defp to_result({:exit, :timeout}), do: {:error, :timeout}
  defp to_result({:exit, _reason}), do: {:error, :worker_crashed}
end
