defmodule Signpost.Robots do
  @moduledoc """
  Writes `robots.txt` text. `Signpost.Policy.robots/1` decides what goes
  in it; this module gets the syntax right.

  Each `Content-Signal` line goes inside its group, after the group's
  `User-agent` lines and before its rules. A parser that skips the line
  must not merge two groups, so it never stands between two `User-agent`
  lines.
  """

  @type signals :: [search: boolean(), ai_input: boolean(), ai_train: boolean()]
  @type group :: {agents :: [String.t()], lines :: [String.t()]}

  @doc """
  The text of groups and sitemaps.

      iex> Signpost.Robots.render_groups([{["*"], ["Allow: /"]}], ["https://example.com/sitemap.xml"])
      "User-agent: *\\nAllow: /\\n\\nSitemap: https://example.com/sitemap.xml\\n"
  """
  @spec render_groups([group()], [String.t()]) :: String.t()
  def render_groups(groups, sitemaps \\ []) do
    groups = Enum.map(groups, fn {agents, lines} -> group(agents, lines) end)
    sitemaps = Enum.map(sitemaps, &"Sitemap: #{&1}")
    blocks = if sitemaps == [], do: groups, else: groups ++ [Enum.join(sitemaps, "\n")]
    Enum.join(blocks, "\n\n") <> "\n"
  end

  @doc """
  A `Content-Signal` line.

      iex> Signpost.Robots.content_signal(search: true, ai_input: false, ai_train: false)
      "Content-Signal: search=yes, ai-input=no, ai-train=no"
  """
  @spec content_signal(signals()) :: String.t()
  def content_signal(signals) do
    values =
      for key <- [:search, :ai_input, :ai_train], Keyword.has_key?(signals, key) do
        name = key |> Atom.to_string() |> String.replace("_", "-")
        "#{name}=#{if signals[key], do: "yes", else: "no"}"
      end

    "Content-Signal: " <> Enum.join(values, ", ")
  end

  defp group(agents, lines),
    do: Enum.map_join(agents, "\n", &"User-agent: #{&1}") <> "\n" <> Enum.join(lines, "\n")
end
