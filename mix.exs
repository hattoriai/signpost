defmodule Signpost.MixProject do
  use Mix.Project

  @version "0.1.1"
  @source_url "https://github.com/hattoriai/signpost"

  def project do
    [
      app: :signpost,
      version: @version,
      elixir: "~> 1.17",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      dialyzer: [
        plt_add_apps: [:mix, :ex_unit, :ssl, :public_key],
        plt_core_path: "priv/plts",
        plt_file: {:no_warn, "priv/plts/project.plt"}
      ],
      package: package(),
      docs: docs(),
      description: description(),
      name: "Signpost",
      source_url: @source_url,
      homepage_url: @source_url
    ]
  end

  def application do
    # :ssl for Signpost.Check.HTTP, which mix signpost.check uses.
    [extra_applications: [:logger, :ssl, :public_key]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      # 1.20.4 and later, for the CVEs it fixed, in the apps that use Signpost.
      {:plug, "~> 1.15 and >= 1.20.4"},
      # HTML into Markdown: Floki parses the page and removes what a
      # selector names (Signpost.Markdown).
      {:floki, "~> 0.37"},
      # HTTP for the live checks (Signpost.Check.HTTP). Mint keeps every
      # header line, where :httpc keeps one of two lines of a name.
      {:mint, "~> 1.6"},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev], runtime: false},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false},
      # Both web servers Phoenix runs on, for the tests over HTTP.
      {:bandit, "~> 1.5", only: :test},
      {:plug_cowboy, "~> 2.7", only: :test},
      # A real LiveView page behind Signpost, for test/signpost/live_view_test.exs.
      {:phoenix, "~> 1.8", only: :test},
      {:phoenix_live_view, "~> 1.1", only: :test}
    ]
  end

  defp description do
    "Show AI agents the way: your pages as Markdown at the same URL, Link headers, " <>
      "robots.txt written from a policy, llms.txt, and a check for all of it."
  end

  defp package do
    [
      name: "signpost",
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url},
      files:
        ~w(lib priv/prompts mix.exs .formatter.exs README.md CHANGELOG.md usage-rules.md LICENSE NOTICE)
    ]
  end

  defp docs do
    [
      main: "readme",
      source_ref: "v#{@version}",
      source_url: @source_url,
      extras: ["README.md", "CHANGELOG.md"],
      groups_for_modules: [
        Policy: [Signpost.Policy, Signpost.Bots],
        Plug: [Signpost, Signpost.Negotiation, Signpost.Paths],
        Markdown: [Signpost.Markdown],
        "robots.txt": [Signpost.Robots, Signpost.Robots.Parser],
        "llms.txt": [Signpost.LlmsTxt],
        Checks: [Signpost.Check, Signpost.Check.Result, Signpost.Check.HTTP, Signpost.Test],
        Prompts: [Signpost.Prompts]
      ]
    ]
  end
end
