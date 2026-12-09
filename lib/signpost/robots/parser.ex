defmodule Signpost.Robots.Parser do
  @moduledoc """
  Reads a `robots.txt` as RFC 9309 does, to answer whether a bot may read a
  path, and where its `Content-Signal` lines are.

  A bot follows every group that names it (case-insensitively), and
  `User-agent: *` only when no group names it. The longest rule that
  matches the path wins, and `Allow` wins a tie. `*` matches any
  characters and `$` the end of the path. A path that no rule matches is
  allowed.
  """

  defstruct groups: [], lines: []

  @type rule :: {:allow | :disallow, String.t()}
  @type group :: %{agents: [String.t()], rules: [rule()], other: [{String.t(), String.t()}]}
  @type line :: {:user_agent | :allow | :disallow | :other, String.t(), String.t()}
  @type t :: %__MODULE__{groups: [group()], lines: [line()]}

  @doc "Parses `robots.txt` text."
  @spec parse(String.t()) :: t()
  def parse(text) do
    lines =
      text
      |> String.split(~r/\r\n|\n|\r/)
      |> Enum.map(&line/1)
      |> Enum.reject(&is_nil/1)

    %__MODULE__{groups: groups(lines), lines: lines}
  end

  defp line(raw) do
    raw = raw |> String.split("#", parts: 2) |> hd() |> String.trim()

    case String.split(raw, ":", parts: 2) do
      [key, value] -> {kind(key), String.trim(key), String.trim(value)}
      _other -> nil
    end
  end

  defp kind(key) do
    case key |> String.trim() |> String.downcase() do
      "user-agent" -> :user_agent
      "allow" -> :allow
      "disallow" -> :disallow
      _other -> :other
    end
  end

  # A group starts at a User-agent line that follows a rule. Other lines,
  # Content-Signal among them, do not end a run of User-agent lines: a
  # parser that ignores them reads the lines around them as one group.
  defp groups(lines) do
    {groups, current} =
      Enum.reduce(lines, {[], nil}, fn
        {:user_agent, _, agent}, {groups, %{rules: []} = current} ->
          {groups, %{current | agents: current.agents ++ [agent]}}

        {:user_agent, _, agent}, {groups, current} ->
          {push(groups, current), %{agents: [agent], rules: [], other: []}}

        {_kind, _key, _value}, {groups, nil} ->
          {groups, nil}

        {kind, _key, value}, {groups, current} when kind in [:allow, :disallow] ->
          {groups, %{current | rules: current.rules ++ [{kind, value}]}}

        {:other, key, value}, {groups, current} ->
          {groups, %{current | other: current.other ++ [{key, value}]}}
      end)

    groups |> push(current) |> Enum.reverse()
  end

  defp push(groups, nil), do: groups
  defp push(groups, current), do: [current | groups]

  @doc "Whether `agent` may read `path` (a path with its query, if any)."
  @spec allowed?(t(), String.t(), String.t()) :: boolean()
  def allowed?(%__MODULE__{} = robots, agent, path) do
    case best_rule(rules_for(robots, agent), path) do
      {:disallow, _} -> false
      _allowed -> true
    end
  end

  @doc "The rules a bot follows: of the groups that name it, else of `*`."
  @spec rules_for(t(), String.t()) :: [rule()]
  def rules_for(%__MODULE__{groups: groups}, agent) do
    agent = String.downcase(agent)

    named =
      Enum.filter(groups, fn group -> Enum.any?(group.agents, &(String.downcase(&1) == agent)) end)

    chosen = if named == [], do: Enum.filter(groups, &("*" in &1.agents)), else: named
    Enum.flat_map(chosen, & &1.rules)
  end

  defp best_rule(rules, path) do
    rules
    |> Enum.reject(fn {_kind, pattern} -> pattern == "" end)
    |> Enum.filter(fn {_kind, pattern} -> matches?(pattern, path) end)
    |> Enum.max_by(fn {kind, pattern} -> {String.length(pattern), kind == :allow} end, fn ->
      nil
    end)
  end

  @doc "Whether a rule's path pattern matches `path`."
  @spec matches?(String.t(), String.t()) :: boolean()
  def matches?(pattern, path) do
    {pattern, anchored?} =
      if String.ends_with?(pattern, "$"),
        do: {String.trim_trailing(pattern, "$"), true},
        else: {pattern, false}

    regex =
      pattern
      |> String.split("*")
      |> Enum.map_join(".*", &Regex.escape/1)
      |> then(&("\\A" <> &1 <> if(anchored?, do: "\\z", else: "")))
      |> Regex.compile!("s")

    Regex.match?(regex, path)
  end

  @doc """
  Problems with the `Content-Signal` lines: one outside a group with
  `Allow` or `Disallow` rules, or between two `User-agent` lines. Empty
  when there are none, and `[:missing]` when there is no line at all.
  """
  @spec content_signal_problems(t()) :: [
          :missing | {:between_user_agents | :outside_group, String.t()}
        ]
  def content_signal_problems(%__MODULE__{lines: lines}) do
    indexed = Enum.with_index(lines)

    signals =
      for {{:other, key, value}, i} <- indexed,
          String.downcase(key) == "content-signal",
          do: {value, i}

    if signals == [] do
      [:missing]
    else
      Enum.flat_map(signals, fn {value, i} -> signal_problem(lines, i, value) end)
    end
  end

  defp signal_problem(lines, i, value) do
    before = lines |> Enum.take(i) |> Enum.reverse() |> Enum.find(&directive?/1)
    next = lines |> Enum.drop(i + 1) |> Enum.find(&directive?/1)

    cond do
      match?({:user_agent, _, _}, before) and match?({:user_agent, _, _}, next) ->
        [{:between_user_agents, value}]

      not in_group_with_rules?(lines, i) ->
        [{:outside_group, value}]

      true ->
        []
    end
  end

  defp directive?({kind, _, _}), do: kind in [:user_agent, :allow, :disallow]

  # The lines of the group around line i: back to the User-agent lines that
  # start it, and on to the next User-agent line that follows a rule.
  defp in_group_with_rules?(lines, i) do
    {before, [_signal | rest]} = Enum.split(lines, i)

    start = before |> Enum.reverse() |> Enum.drop_while(&(not match?({:user_agent, _, _}, &1)))
    has_agent? = start != []

    group_before =
      before |> Enum.reverse() |> Enum.take_while(&(not match?({:user_agent, _, _}, &1)))

    group_after = Enum.take_while(rest, &(not match?({:user_agent, _, _}, &1)))

    has_agent? and
      Enum.any?(
        group_before ++ group_after,
        &match?({kind, _, _} when kind in [:allow, :disallow], &1)
      )
  end
end
