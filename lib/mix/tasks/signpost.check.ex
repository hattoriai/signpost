defmodule Mix.Tasks.Signpost.Check do
  @shortdoc "Checks whether AI agents can read a site as its policy says"

  @moduledoc """
  Checks pages as an AI agent finds them, by the rules of `Signpost.Check`,
  and prints a fix for each rule that fails.

  With a policy, give the site's address and, if you like, paths or
  patterns, as a router names them. Each page is held to the policy's rules
  for its path. With no paths, every page the policy names is checked; a
  `*` pattern stands for its `examples:`.

      $ mix signpost.check --policy MyAppWeb.AgentPolicy https://example.com
      $ mix signpost.check --policy MyAppWeb.AgentPolicy https://example.com /pricing "/docs/*"

  Without a policy, give full URLs. Every rule must pass, as on
  https://agent-visibility-check.netlify.app/:

      $ mix signpost.check https://example.com/ https://example.com/pricing

  With `--static`, only the policy is checked, and nothing is fetched: its
  own problems (`Signpost.Policy.lint/1`), and its `llms.txt`. Use it in CI
  before a deploy, and run the full check after:

      $ mix signpost.check --policy MyAppWeb.AgentPolicy --static

  ## Options

    * `--policy Module` - a module that uses `Signpost.Policy`.
    * `--static` - check the policy only.
    * `--skip rule`, `--only rule` - leave out a rule, or run only these
      (repeat for more).
    * `--prompt` - after the results, print a prompt for your coding agent
      to fix what failed. `--copy` copies it to the clipboard too.

  It exits with status 1 when a rule fails. It contacts only the site you
  name.
  """

  use Mix.Task

  alias Mix.Tasks.Signpost.Prompt
  alias Signpost.Check
  alias Signpost.Policy
  alias Signpost.Prompts

  @switches [
    policy: :string,
    static: :boolean,
    skip: :keep,
    only: :keep,
    prompt: :boolean,
    copy: :boolean
  ]

  @impl Mix.Task
  def run(argv) do
    {opts, args} = OptionParser.parse!(argv, strict: @switches)
    policy = load_policy(opts[:policy])

    passed? =
      if opts[:static] do
        static(
          policy || Mix.raise("--static checks a policy: give --policy MyAppWeb.AgentPolicy")
        )
      else
        live(args, policy, opts)
      end

    unless passed?, do: exit({:shutdown, 1})
  end

  defp load_policy(nil), do: nil

  defp load_policy(name) do
    if Mix.Project.get(), do: Mix.Task.run("compile")

    module =
      try do
        Module.safe_concat([name])
      rescue
        ArgumentError -> Mix.raise("There is no module #{name}")
      end

    unless Code.ensure_loaded?(module) and function_exported?(module, :__signpost__, 0),
      do: Mix.raise("#{name} does not use Signpost.Policy")

    Policy.fetch(module)
  end

  ## Static

  defp static(policy) do
    problems = Policy.lint(policy) ++ llms_txt_problems(policy)
    Mix.shell().info([:bright, "\nThe policy", :reset, "  #{length(problems)} problems\n"])

    for {level, message} <- problems do
      {mark, color} = if level == :error, do: {"FAIL", :red}, else: {"warn", :yellow}
      Mix.shell().info([color, "  #{mark}  ", :reset, message])
    end

    if problems == [], do: Mix.shell().info([:green, "  pass  ", :reset, "no problems"])
    not Enum.any?(problems, &match?({:error, _}, &1))
  end

  defp llms_txt_problems(%Policy{llms_txt: nil}), do: []

  defp llms_txt_problems(policy) do
    text = Signpost.llms_txt_text(policy.llms_txt)

    closed =
      for [url] <- Regex.scan(~r/\]\(([^)\s]+)\)/, text, capture: :all_but_first),
          path = URI.parse(url).path,
          is_binary(path),
          page = Signpost.Paths.page_path(path) || path,
          not Policy.allowed?(policy, :ai_search, page),
          do: {:error, "llms.txt links to #{path}, which AI search bots may not read"}

    Signpost.LlmsTxt.problems(text) ++ closed
  end

  ## Live

  defp live(args, policy, opts) do
    urls = urls(args, policy)
    rule_opts = rule_opts(opts) ++ if(policy, do: [policy: policy], else: [])

    results =
      Enum.map(urls, fn url ->
        results = Check.run(url, [fetch: &Check.HTTP.fetch/3] ++ rule_opts)
        print(url, results)
        {url, results}
      end)

    passed? = Enum.all?(results, fn {_url, results} -> Check.passed?(results) end)
    if opts[:prompt] == true and not passed?, do: prompt(results, policy, opts)
    passed?
  end

  defp urls([], _policy), do: Mix.raise("Name the site: mix signpost.check https://example.com")
  defp urls(urls, nil), do: urls

  defp urls([base | paths], policy) do
    base = String.trim_trailing(base, "/")

    paths =
      case paths do
        [] -> Policy.paths(policy)
        paths -> Enum.flat_map(paths, &expand(&1, policy))
      end

    if paths == [],
      do: Mix.raise("The policy names no page to check: give its * patterns examples:")

    Enum.map(paths, &(base <> &1))
  end

  # A pattern stands for the policy's paths it matches.
  defp expand(path, policy) do
    if String.ends_with?(path, "*") do
      case Enum.filter(Policy.paths(policy), &Signpost.Paths.matches?(&1, [path])) do
        [] -> Mix.raise("No path in the policy matches #{path}: give it examples:")
        paths -> paths
      end
    else
      [path]
    end
  end

  defp rule_opts(opts) do
    skip = [skip: rules(opts, :skip)]
    if Keyword.has_key?(opts, :only), do: skip ++ [only: rules(opts, :only)], else: skip
  end

  defp rules(opts, key) do
    known = Map.new(Check.rules(), &{Atom.to_string(&1), &1})

    for name <- Keyword.get_values(opts, key) do
      Map.get(known, name) ||
        Mix.raise("Unknown rule #{name}. Rules: #{Enum.join(Map.keys(known), ", ")}")
    end
  end

  defp print(url, results) do
    counted = Enum.reject(results, &(&1.status == :skip))
    passed = Enum.count(counted, &(&1.status != :fail))
    Mix.shell().info([:bright, "\n#{url}", :reset, "  #{passed}/#{length(counted)}\n"])

    for result <- results do
      {mark, color} =
        case result.status do
          :pass -> {"pass", :green}
          :warn -> {"warn", :yellow}
          :skip -> {"skip", :faint}
          :fail -> {"FAIL", :red}
        end

      Mix.shell().info([color, "  #{mark}  ", :reset, "#{result.rule}: #{result.detail}"])
      if result.fix && result.status != :pass, do: Mix.shell().info("        fix: #{result.fix}")
    end
  end

  defp prompt(results, policy, opts) do
    text =
      Prompts.render("fix", %{
        results: Prompts.describe_results(results),
        policy: if(policy, do: Prompts.describe_policy(policy), else: "No policy was given.")
      })

    Mix.shell().info(["\n", :bright, "A prompt for your coding agent:", :reset, "\n\n", text])
    if opts[:copy], do: Prompt.copy_or_say(text)
  end
end
