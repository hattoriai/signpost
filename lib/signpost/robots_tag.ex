defmodule Signpost.RobotsTag do
  @moduledoc """
  Reads and writes `X-Robots-Tag` values, and the `<meta name="robots">`
  tags that say the same in HTML.

  A value is a list of directives, separated by commas, for every
  crawler (`noindex, nosnippet`), or for one crawler, named before a
  colon (`googlebot: max-snippet:0`). Directives that take a value
  (`max-snippet:20`) are not read as a crawler's name.

  Signpost writes the directives for every crawler on one line, first,
  and then a line for each crawler. A server that joins header lines of
  the same name into one (Cowboy does) then still sends the directives
  for every crawler before the first crawler's name.
  """

  # Directives that take a value after a colon: the word before the colon
  # is not a crawler's name.
  @valued ~w(max-snippet max-image-preview max-video-preview unavailable_after)

  # Directives Google and Bing document.
  @known ~w(all noindex nofollow none nosnippet indexifembedded notranslate noimageindex noarchive nocache) ++
           @valued

  @type entry :: {agent :: String.t() | nil, directives :: [String.t()]}
  @type directives :: %{optional(String.t() | nil) => MapSet.t(String.t())}

  @doc """
  The crawler and the directives of one value, or an error.

      iex> Signpost.RobotsTag.parse_entry("nosnippet, max-snippet:0")
      {:ok, {nil, ["nosnippet", "max-snippet:0"]}}
      iex> Signpost.RobotsTag.parse_entry("Googlebot: max-snippet: 20")
      {:ok, {"googlebot", ["max-snippet:20"]}}
  """
  @spec parse_entry(String.t()) :: {:ok, entry()} | {:error, String.t()}
  def parse_entry(value) when is_binary(value) do
    {agent, rest} = split_agent(value)
    directives = directives(rest)

    cond do
      String.contains?(value, ["\r", "\n"]) ->
        {:error, "#{inspect(value)} has a line break"}

      directives == [] ->
        {:error, "#{inspect(value)} names no directive"}

      agent && not Regex.match?(~r/^[a-z0-9_.-]+$/, agent) ->
        {:error, "#{inspect(value)}: #{inspect(agent)} is not a crawler's name"}

      Enum.any?(directives, &named_inside?/1) ->
        {:error,
         "#{inspect(value)} names a crawler after other directives; give each crawler a value of its own"}

      true ->
        {:ok, {agent, directives}}
    end
  end

  def parse_entry(value), do: {:error, "#{inspect(value)} is not a string"}

  @doc """
  The directives that header values give each crawler, `nil` for every
  crawler. In one value, the directives before the first crawler's name
  are for every crawler, and those after a name are for that crawler.
  `none` stands for `noindex` and `nofollow`.

      iex> Signpost.RobotsTag.parse(["noindex, googlebot: nosnippet, max-snippet:0"])
      %{nil => MapSet.new(["noindex"]), "googlebot" => MapSet.new(["max-snippet:0", "nosnippet"])}
  """
  @spec parse([String.t()]) :: directives()
  def parse(values) do
    for value <- values,
        {agent, piece} <- pieces(value),
        directive <- directives(piece),
        reduce: %{} do
      acc -> Map.update(acc, agent, MapSet.new([directive]), &MapSet.put(&1, directive))
    end
  end

  # Each comma-separated piece of a value, with the crawler it is for: the
  # last crawler named before it, or nil.
  defp pieces(value) do
    value
    |> String.split(",")
    |> Enum.map_reduce(nil, fn piece, agent ->
      case split_agent(piece) do
        {nil, directive} -> {{agent, directive}, agent}
        {named, directive} -> {{named, directive}, named}
      end
    end)
    |> elem(0)
  end

  @doc """
  The directives that a page's `<meta>` tags give each crawler:
  `<meta name="robots">` for every crawler, and `<meta name="googlebot">`
  (or another crawler in `agents`) for one.
  """
  @spec from_meta(Floki.html_tree(), [String.t()]) :: directives()
  def from_meta(document, agents \\ []) do
    agents = Enum.map(["googlebot", "bingbot" | agents], &String.downcase/1)

    for meta <- Floki.find(document, "meta[name][content]"),
        name = meta |> Floki.attribute("name") |> hd() |> String.downcase() |> String.trim(),
        name == "robots" or name in agents,
        directive <- meta |> Floki.attribute("content") |> hd() |> directives(),
        reduce: %{} do
      acc ->
        agent = if name == "robots", do: nil, else: name
        Map.update(acc, agent, MapSet.new([directive]), &MapSet.put(&1, directive))
    end
  end

  @doc "Directives from two sources, together."
  @spec merge(directives(), directives()) :: directives()
  def merge(a, b), do: Map.merge(a, b, fn _agent, x, y -> MapSet.union(x, y) end)

  @doc """
  Whether `directives` keep `agent` (or every crawler, for `nil`) from
  listing the page: a `noindex` for every crawler, or for that one.
  """
  @spec noindex?(directives(), String.t() | nil) :: boolean()
  def noindex?(directives, agent \\ nil), do: "noindex" in for_agent(directives, agent)

  @doc "The directives `agent` follows: its own and those for every crawler."
  @spec for_agent(directives(), String.t() | nil) :: MapSet.t(String.t())
  def for_agent(directives, nil), do: Map.get(directives, nil, MapSet.new())

  def for_agent(directives, agent),
    do: MapSet.union(for_agent(directives, nil), Map.get(directives, agent, MapSet.new()))

  @doc """
  The header lines for a page: `noindex` when it may not be listed, then
  the policy's values, those for every crawler on one line, first.

      iex> Signpost.RobotsTag.lines(false, ["googlebot: max-snippet:0", "nosnippet"])
      ["noindex, nosnippet", "googlebot: max-snippet:0"]
      iex> Signpost.RobotsTag.lines(true, [])
      []
  """
  @spec lines(boolean(), [String.t()]) :: [String.t()]
  def lines(index?, values) do
    entries = for value <- values, {:ok, entry} = parse_entry(value), do: entry
    entries = if index?, do: entries, else: [{nil, ["noindex"]} | entries]

    {all, named} = Enum.split_with(entries, fn {agent, _} -> agent == nil end)

    all_line =
      case all |> Enum.flat_map(&elem(&1, 1)) |> Enum.uniq() do
        [] -> []
        directives -> [Enum.join(directives, ", ")]
      end

    named_lines =
      named
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map(fn {agent, lists} ->
        "#{agent}: " <> (lists |> List.flatten() |> Enum.uniq() |> Enum.join(", "))
      end)

    all_line ++ named_lines
  end

  @doc "The directives in `values` that neither Google nor Bing documents."
  @spec unknown([String.t()]) :: [String.t()]
  def unknown(values) do
    for value <- values,
        {:ok, {_agent, directives}} = parse_entry(value),
        directive <- directives,
        directive |> String.split(":") |> hd() |> Kernel.in(@known) |> Kernel.not(),
        uniq: true,
        do: directive
  end

  defp split_agent(value) do
    case String.split(value, ":", parts: 2) do
      [left, right] ->
        left = left |> String.trim() |> String.downcase()

        if left in @valued or String.contains?(left, ","),
          do: {nil, value},
          else: {left, right}

      [_one] ->
        {nil, value}
    end
  end

  # A directive such as "googlebot:nosnippet" inside a list: a crawler's
  # name where only directives belong.
  defp named_inside?(directive) do
    case String.split(directive, ":", parts: 2) do
      [name, _value] -> name not in @valued
      [_name] -> false
    end
  end

  defp directives(text) do
    text
    |> String.split(",")
    |> Enum.map(&normalize/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.flat_map(fn
      "none" -> ["noindex", "nofollow"]
      directive -> [directive]
    end)
  end

  defp normalize(directive) do
    directive |> String.trim() |> String.downcase() |> String.replace(~r/\s*:\s*/, ":")
  end
end
