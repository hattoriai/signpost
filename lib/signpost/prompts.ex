defmodule Signpost.Prompts do
  @moduledoc """
  Prompts for a coding agent, for the work Signpost cannot do by itself:
  the policy (a decision for the site's owner), the words of `llms.txt`,
  and fixes to templates. They ship in `priv/prompts/`, and
  `mix signpost.prompt` fills them in with your site and prints them, or
  copies them, ready to paste into Claude Code, Codex, Cursor or another
  agent.

    * `setup` - add Signpost to a Phoenix app, from the policy questions
      to a passing test.
    * `policy` - the questions to ask the site's owner, and how to write
      the answers as a `Signpost.Policy`.
    * `llms_txt` - write `/llms.txt` for the site.
    * `fix` - fix what the checks found (from `mix signpost.check --prompt`).
  """

  @names ~w(setup policy llms_txt fix)

  @doc "The names of the prompts."
  @spec names() :: [String.t()]
  def names, do: @names

  @doc """
  The prompt `name`, with its `{{placeholders}}` filled in from `assigns`.
  A placeholder with no value says so.
  """
  @spec render(String.t(), %{optional(atom()) => String.t()}) :: String.t()
  def render(name, assigns \\ %{}) when name in @names do
    assigns = Map.new(assigns, fn {key, value} -> {to_string(key), value} end)

    :signpost
    |> :code.priv_dir()
    |> Path.join("prompts/#{name}.md")
    |> File.read!()
    |> then(&Regex.replace(~r/\{\{(\w+)\}\}/, &1, fn _, key -> fill(Map.get(assigns, key)) end))
  end

  defp fill(nil), do: "(not given)"
  defp fill(""), do: "(none)"
  defp fill(value), do: value

  @doc "A policy as a Markdown table, for a prompt."
  @spec describe_policy(Signpost.Policy.t()) :: String.t()
  def describe_policy(%Signpost.Policy{} = policy) do
    row = fn pattern, s ->
      "| `#{pattern}` | #{yes(s[:search])} | #{yes(s[:ai_input])} | #{yes(s[:ai_train])} | #{yes(s[:markdown])} |"
    end

    rows = [
      row.("defaults", policy.defaults) | Enum.map(policy.rules, &row.(&1.pattern, &1.settings))
    ]

    Enum.join(
      [
        "| Path | search | ai_input | ai_train | markdown |",
        "| --- | --- | --- | --- | --- |" | rows
      ],
      "\n"
    )
  end

  @doc "Check results as a Markdown list, for the `fix` prompt."
  @spec describe_results([{String.t(), [Signpost.Check.Result.t()]}]) :: String.t()
  def describe_results(results_by_url) do
    Enum.map_join(results_by_url, "\n", fn {url, results} ->
      failed = Enum.filter(results, &(&1.status in [:fail, :warn]))

      lines = Enum.map(failed, &describe_result/1)

      "- #{url}\n" <> if(lines == [], do: "  - everything passes", else: Enum.join(lines, "\n"))
    end)
  end

  defp describe_result(result) do
    fix = if result.fix, do: "\n    Suggested fix: #{result.fix}", else: ""
    "  - `#{result.rule}` (#{result.status}): #{result.detail}" <> fix
  end

  defp yes(nil), do: "-"
  defp yes(true), do: "yes"
  defp yes(false), do: "no"
  defp yes({module, function}), do: "`#{inspect(module)}.#{function}/1`"

  @doc """
  Copies `text` to the clipboard with the first tool there is: `pbcopy`,
  `wl-copy`, `xclip` or `clip.exe`. `:ok`, or `{:error, :no_clipboard}`.
  """
  @spec copy(String.t()) :: :ok | {:error, :no_clipboard}
  def copy(text) do
    tools = [
      {"pbcopy", []},
      {"wl-copy", []},
      {"xclip", ["-selection", "clipboard"]},
      {"clip.exe", []}
    ]

    case Enum.find(tools, fn {tool, _} -> System.find_executable(tool) end) do
      nil ->
        {:error, :no_clipboard}

      {tool, args} ->
        port = Port.open({:spawn_executable, System.find_executable(tool)}, [:binary, args: args])
        send(port, {self(), {:command, text}})
        send(port, {self(), :close})
        :ok
    end
  end
end
