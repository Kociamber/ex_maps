defmodule ExMaps.MixProject do
  use Mix.Project
  @version "2.0.0"
  @github_url "https://github.com/Kociamber/ex_maps"

  def project do
    [
      app: :ex_maps,
      name: "ExMaps",
      version: @version,
      elixir: "~> 1.18",
      description:
        "Google Maps Platform client: Routes, Places (New), Geocoding, Elevation, Time Zone, plus the legacy Directions and Distance Matrix APIs",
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
        source_ref: "v#{@version}",
        extras: [
          "README.md",
          "guides/upgrading_to_2_0.md",
          "guides/migrating_to_routes.md",
          "guides/coming_from_google_maps.md",
          "CHANGELOG.md"
        ],
        groups_for_extras: [Guides: ~r{guides/}],
        skip_undefined_reference_warnings_on: ["CHANGELOG.md", "guides/upgrading_to_2_0.md"]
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
      {:req, "~> 0.7.5"}
    ]
  end
end
