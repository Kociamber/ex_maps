defmodule ExMaps.ApplicationSpecTest do
  use ExUnit.Case, async: true

  test "the application does not depend on GUI, debugging or unused applications" do
    applications = Application.spec(:ex_maps, :applications)

    for app <- [:wx, :observer, :runtime_tools, :et, :shards, :hackney, :httpoison, :nebulex] do
      refute app in applications, "#{inspect(app)} must not be a runtime dependency of :ex_maps"
    end
  end
end
