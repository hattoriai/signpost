defmodule Mix.Tasks.Signpost.Check do
  @shortdoc "Checks whether AI agents can read a page"

  @moduledoc """
  Checks pages as an AI agent finds them, by the rules of `Signpost.Check`,
  and prints a fix for each rule that fails.

      $ mix signpost.check https://example.com/
      $ mix signpost.check https://example.com/ https://example.com/pricing
      $ mix signpost.check https://example.com/ --skip robots

  ## Options

    * `--skip rule` - leave a rule out (repeat for more), for a rule you
      fail by choice, such as `robots` on a site that blocks AI training.
    * `--only rule` - run only this rule (repeat for more).

  It exits with status 1 when a rule fails. It contacts only the site you
  name.
  """

  use Mix.Task

  alias Signpost.Check

  @impl Mix.Task
  def run(argv) do
    {opts, urls} = OptionParser.parse!(argv, strict: [skip: :keep, only: :keep])

    if urls == [], do: Mix.raise("Name at least one URL: mix signpost.check https://example.com/")

    rule_opts =
      [skip: rules(opts, :skip)]
      |> then(
        &if(Keyword.has_key?(opts, :only),
          do: Keyword.put(&1, :only, rules(opts, :only)),
          else: &1
        )
      )

    passed? =
      Enum.map(urls, fn url ->
        results = Check.run(url, [fetch: &Check.HTTP.fetch/3] ++ rule_opts)
        print(url, results)
        Check.passed?(results)
      end)

    unless Enum.all?(passed?), do: exit({:shutdown, 1})
  end

  defp rules(opts, key) do
    known = Map.new(Check.rules(), &{Atom.to_string(&1), &1})

    for name <- Keyword.get_values(opts, key) do
      Map.get(known, name) ||
        Mix.raise("Unknown rule #{name}. Rules: #{Enum.join(Map.keys(known), ", ")}")
    end
  end

  defp print(url, results) do
    passed = Enum.count(results, &(&1.status != :fail))
    Mix.shell().info([:bright, "\n#{url}", :reset, "  #{passed}/#{length(results)}\n"])

    for result <- results do
      {mark, color} =
        case result.status do
          :pass -> {"pass", :green}
          :warn -> {"warn", :yellow}
          :fail -> {"FAIL", :red}
        end

      Mix.shell().info([color, "  #{mark}  ", :reset, "#{result.rule}: #{result.detail}"])
      if result.fix, do: Mix.shell().info("        fix: #{result.fix}")
    end
  end
end
