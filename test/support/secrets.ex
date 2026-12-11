defmodule ExMaps.TestSecrets do
  @moduledoc """
  Asserts that the test API key never reaches logs or results.
  """
  import ExUnit.Assertions, only: [refute: 1]
  import ExUnit.CaptureLog, only: [with_log: 1]

  @key "TEST_SECRET_KEY"

  @doc """
  Runs `fun`, refutes that the test API key appears in its log or in the inspected result,
  and returns the result.
  """
  @spec without_secret_leak((-> result)) :: result when result: term()
  def without_secret_leak(fun) do
    {result, log} = with_log(fun)
    refute log =~ @key
    refute inspect(result) =~ @key
    result
  end
end
