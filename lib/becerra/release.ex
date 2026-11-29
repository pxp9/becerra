defmodule Becerra.Release do
  @moduledoc """
  Release tasks, run from the container image:

      bin/becerra eval "Becerra.Release.migrate()"
  """

  @app :becerra

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _fun_return, _apps} =
        Ecto.Migrator.with_repo(repo, fn repo -> Ecto.Migrator.run(repo, :up, all: true) end)
    end
  end

  def rollback(repo, version) do
    load_app()

    {:ok, _fun_return, _apps} =
      Ecto.Migrator.with_repo(repo, fn repo -> Ecto.Migrator.run(repo, :down, to: version) end)
  end

  defp repos, do: Application.fetch_env!(@app, :ecto_repos)

  defp load_app do
    Application.load(@app)
  end
end
