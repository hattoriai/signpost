defmodule Mix.Tasks.Signpost.Gen.LlmsTxt do
  @shortdoc "Drafts an llms.txt from a site's pages"

  @moduledoc """
  Drafts an `llms.txt` from the pages you name, on a running site: the
  site's name, each page's title, its Markdown address and its
  description. The draft is a start, not the file: the summary and the
  choice of pages are yours.

      $ mix signpost.gen.llms_txt https://example.com / /about /pricing /docs/
      $ mix signpost.gen.llms_txt http://localhost:4000 / /about --output priv/llms.txt

  Then finish it by hand, or ask your coding agent to, with the prompt
  that ships with Signpost:

      $ cat deps/signpost/priv/prompts/llms_txt.md

  ## Options

    * `--output path` - write the draft to a file instead of printing it.
      An existing file is not replaced.
  """

  use Mix.Task

  alias Signpost.Check.HTTP

  @impl Mix.Task
  def run(argv) do
    {opts, args} = OptionParser.parse!(argv, strict: [output: :string])

    {base, paths} =
      case args do
        [base | paths] when paths != [] ->
          {String.trim_trailing(base, "/"), paths}

        _other ->
          Mix.raise(
            "Name the site and its pages: mix signpost.gen.llms_txt https://example.com / /about"
          )
      end

    pages = Enum.map(paths, &page(base, &1))
    name = site_name(pages) || URI.parse(base).host
    summary = (List.first(pages) || %{})[:description] || "TODO: what the site is, in one line."

    links =
      Enum.map(
        pages,
        &{&1.title, &1.markdown_url, &1.description || "TODO: what this page is for"}
      )

    draft = Signpost.LlmsTxt.render(name, summary, [{"Pages", links}])

    case opts[:output] do
      nil ->
        Mix.shell().info(draft)

      path ->
        if File.exists?(path),
          do: Mix.raise("#{path} exists. Choose another --output, or remove it first.")

        File.mkdir_p!(Path.dirname(path))
        File.write!(path, draft)
        Mix.shell().info("Wrote a draft to #{path}.")
    end

    Mix.shell().info("""

    This is a draft. Read every line, then:
      - write the summary: what the site is, for someone who has never heard of it
      - keep the pages an agent should read first, and group them under H2 sections
      - move pages that are useful but not essential under "## Optional"
    Signpost's prompt for a coding agent: #{prompt_path()}
    """)
  end

  defp page(base, path) do
    url = base <> path
    markdown_url = base <> Signpost.Paths.markdown_path(path)

    case HTTP.fetch(:get, url, [{"accept", "text/html"}]) do
      {:ok, %{status: 200, body: body}} ->
        {:ok, document} = Floki.parse_document(body)

        %{
          title: title(document) || path,
          description: meta(document, "description"),
          site_name: meta(document, "og:site_name"),
          markdown_url: markdown_url
        }

      other ->
        Mix.raise("#{url} did not answer 200: #{inspect(other, limit: 3)}")
    end
  end

  defp title(document) do
    [Floki.find(document, "h1"), Floki.find(document, "title")]
    |> Enum.find_value(fn
      [node | _] ->
        node |> Floki.text() |> String.replace(~r/\s+/u, " ") |> String.trim() |> blank()

      [] ->
        nil
    end)
  end

  defp meta(document, name) do
    document
    |> Floki.find(~s(meta[name="#{name}"], meta[property="#{name}"]))
    |> Floki.attribute("content")
    |> List.first()
    |> blank()
  end

  defp site_name(pages), do: Enum.find_value(pages, & &1.site_name)

  defp blank(nil), do: nil
  defp blank(text), do: if(String.trim(text) == "", do: nil, else: String.trim(text))

  defp prompt_path, do: Path.join(:code.priv_dir(:signpost), "prompts/llms_txt.md")
end
