defmodule Becerra.MixProject do
  use Mix.Project

  def project do
    env = Mix.env()

    [
      app: :becerra,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(env),
      elixirc_options: [warnings_as_errors: true, module_definition: :interpreted],
      consolidate_protocols: env == :prod,
      start_permanent: env == :prod,
      gettext: [
        write_reference_line_numbers: false,
        write_reference_comments: false,
        sort_by_msgid: :case_sensitive,
        fuzzy_threshold: 1.0
      ],
      aliases: aliases(env),
      deps: deps(),
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {Becerra.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  def cli do
    [
      preferred_envs: [precommit: :test]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      ## Phoenix
      {:phoenix, "~> 1.8.9"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, ">= 0.0.0"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.2.0"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:phoenix_live_dashboard, "~> 0.8.3"},
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.5", runtime: Mix.env() == :dev},
      {:heroicons,
       github: "tailwindlabs/heroicons",
       tag: "v2.2.0",
       sparse: "optimized",
       app: false,
       compile: false,
       depth: 1},
      {:daisyui,
       github: "saadeghi/daisyui",
       tag: "v5.5.20",
       sparse: "packages/bundle",
       app: false,
       compile: false,
       depth: 1},

      ## Telemetry
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:gettext, "~> 1.0"},
      {:jason, "~> 1.2"},
      {:dns_cluster, "~> 0.3.1"},
      {:bandit, "~> 1.5"},

      ### App specific apps
      {:dotenvy, "~> 1.2", only: :dev},
      {:ueberauth, "~> 0.10"},
      {:ueberauth_oidcc, "~> 0.5"},
      {:req, "~> 0.5"},
      {:ex_gram, "~> 0.72.0"},
      {:feed_reader, "~> 0.5.0"},
      {:oban, "~> 2.24"},

      ## Linters
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:excellent_migrations, "~> 0.1", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.19.0", only: [:dev, :test], runtime: false}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases(env) do
    dev_seeds = if env == :dev, do: ["run priv/repo/seeds.exs"], else: []

    [
      setup: ["deps.get", "ecto.setup", "assets.setup", "assets.build"],
      "ecto.setup": ["ecto.create", "ecto.migrate"] ++ dev_seeds,
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": ["compile", "tailwind becerra", "esbuild becerra"],
      "assets.deploy": [
        "tailwind becerra --minify",
        "esbuild becerra --minify",
        "phx.digest"
      ],
      precommit: [
        "hex.audit",
        "format --check-formatted",
        "excellent_migrations.check_safety",
        "gettext.extract --check-up-to-date",
        "compile --warnings-as-errors",
        "credo --strict",
        "sobelow --config",
        "cmd scripts/dialyzer.sh",
        "test"
      ]
    ]
  end
end
