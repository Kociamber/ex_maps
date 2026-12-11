defmodule ExMaps.MixProject do
  use Mix.Project
  @github_url "https://github.com/Kociamber/ex_maps"

  def project do
    [
      app: :ex_maps,
      name: "ExMaps",
      version: "1.2.0",
      elixir: "~> 1.17",
      description: "Google Maps Directions and Distance Matrix (Legacy) API client",
      source_url: @github_url,
      homepage_url: @github_url,
      package: [
        maintainers: ["Rafał Kociszewski"],
        licenses: ["MIT"],
        links: %{"GitHub" => @github_url},
        files: ~w(lib .formatter.exs mix.exs README.md LICENSE.md CHANGELOG.md)
      ],
      dialyzer: [
        plt_file: {:no_warn, "_build/plts/dialyzer.plt"},
        format: :dialyxir
      ],
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      docs: [
        main: "readme",
        extras: ["README.md", "CHANGELOG.md"],
        skip_undefined_reference_warnings_on: ["CHANGELOG.md"]
      ]
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {ExMaps.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp deps do
    [
      {:bypass, "~> 2.1", only: :test},
      {:castore, "~> 1.0"},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.31", only: :dev, runtime: false},
      {:jason, "~> 1.4"},
      {:nebulex, "~> 2.6"},
      {:req, "~> 0.7.5"}
    ]
  end
end
