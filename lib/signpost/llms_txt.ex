defmodule Signpost.LlmsTxt do
  @moduledoc """
  `/llms.txt`, in the format of [llmstxt.org](https://llmstxt.org/): an H1
  with the site's name, a one-line `>` summary, then H2 sections that list
  links as `- [Title](url): what it is for`. It is a README for agents, not
  a sitemap: list the pages an agent should read first.

  The structure is Signpost's to get right; the words are yours. Write the
  file by hand, or start from `mix signpost.gen.llms_txt`, which drafts it
  from your pages and leaves the summary and the choices to you (or to
  your coding agent, with `priv/prompts/llms_txt.md`).

  Serve it with the plug's `:llms_txt` option.
  """

  @type link :: {title :: String.t(), url :: String.t(), note :: String.t() | nil}
  @type section :: {heading :: String.t(), [link()]}

  @doc """
  The text of an llms.txt.

      iex> Signpost.LlmsTxt.render("Acme", "Acme makes anvils.", [
      ...>   {"Docs", [{"Install", "https://acme.test/install.md", "how to install"}]}
      ...> ])
      "# Acme\\n\\n> Acme makes anvils.\\n\\n## Docs\\n\\n- [Install](https://acme.test/install.md): how to install\\n"
  """
  @spec render(String.t(), String.t(), [section()], String.t() | nil) :: String.t()
  def render(name, summary, sections, details \\ nil) do
    head = ["# #{name}", "> #{summary}"] ++ if(details, do: [details], else: [])

    body =
      Enum.map(sections, fn {heading, links} ->
        "## #{heading}\n\n" <> Enum.map_join(links, "\n", &link/1)
      end)

    Enum.join(head ++ body, "\n\n") <> "\n"
  end

  defp link({title, url, nil}), do: "- [#{title}](#{url})"
  defp link({title, url, note}), do: "- [#{title}](#{url}): #{note}"

  @doc """
  Problems with an llms.txt's structure, as `{:error | :warning, message}`.
  An empty list means it is well formed. Errors are what the agent
  visibility checks fail on; warnings are what the format asks for.
  """
  @spec problems(String.t()) :: [{:error | :warning, String.t()}]
  def problems(text) do
    lines = text |> String.split(~r/\r\n|\n/) |> Enum.map(&String.trim_trailing/1)
    content = Enum.reject(lines, &(&1 == ""))
    sections = sections(lines)

    [
      unless(match?(["# " <> _ | _], content),
        do: {:error, "the file does not start with an H1 (`# Name`)"}
      ),
      if(sections == [], do: {:error, "there is no H2 section (`## Section`)"}),
      if(sections != [] and Enum.all?(sections, fn {_, links} -> links == [] end),
        do: {:error, "no section lists a link as `- [Title](url)`"}
      ),
      unless(Enum.any?(content, &String.starts_with?(&1, "> ")),
        do: {:warning, "there is no one-line `>` summary after the H1"}
      ),
      if(Enum.count(content, &String.starts_with?(&1, "# ")) > 1,
        do: {:warning, "there is more than one H1"}
      )
    ]
    |> Enum.reject(&is_nil/1)
    |> Kernel.++(empty_sections(sections))
  end

  defp sections(lines) do
    lines
    |> Enum.chunk_while(
      nil,
      fn
        "## " <> heading, nil ->
          {:cont, {heading, []}}

        "## " <> heading, current ->
          {:cont, close(current), {heading, []}}

        line, {heading, links} ->
          {:cont, {heading, if(link?(line), do: [line | links], else: links)}}

        _line, nil ->
          {:cont, nil}
      end,
      fn
        nil -> {:cont, nil}
        current -> {:cont, close(current), nil}
      end
    )
  end

  defp close({heading, links}), do: {heading, Enum.reverse(links)}

  defp link?(line), do: Regex.match?(~r/^\s*[-*]\s+\[[^\]]+\]\([^)\s]+\)/, line)

  defp empty_sections(sections) do
    for {heading, []} <- sections, do: {:warning, "the section `#{heading}` lists no links"}
  end
end
