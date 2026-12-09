defmodule Signpost.Markdown do
  @moduledoc """
  A page's HTML as Markdown, for agents. It works from the HTML the page
  has just rendered, so there is no second copy of the words to keep in
  step.

  It reads the first element that a `:content` selector finds (by default
  `main`, then `article`, then `body`). It keeps headings, paragraphs,
  lists, tables, quotes, code and links, and makes every link absolute.
  It removes what a `:skip` selector finds, and always removes navigation,
  forms, buttons, scripts, styles, frames and anything hidden.

  ## Options

    * `:url` - the page's address, to make links absolute. Required.
    * `:content` - CSS selectors for the part of the page to read, tried
      in order. Default: `["main", "article", "body"]`.
    * `:skip` - more CSS selectors for parts to leave out, for example
      `"footer"` or `".cookie-banner"`. An element marked
      `data-signpost="skip"` is always left out.
    * `:images` - `:alt` (the default) writes `![alt](src)` for an image
      with alt text and leaves out an image without it. `:drop` leaves out
      every image, `:link` writes every image, with or without alt text.
    * `:media` - `:drop` (the default) leaves out video and audio.
      `:link` writes `[Video: label](src)`, with the label from
      `aria-label` or `aria-labelledby`.
  """

  @always_skip ~w(head script style template noscript svg nav form button select input textarea
                  dialog iframe object embed canvas [hidden] [aria-hidden=true] [data-signpost=skip])
  @inline ~w(a abbr b br cite code em i img kbd mark q s small span strong sub sup time u)
  @media ~w(video audio)
  @default_content ["main", "article", "body"]

  @type option ::
          {:url, String.t()}
          | {:content, [String.t()]}
          | {:skip, [String.t()]}
          | {:images, :alt | :drop | :link}
          | {:media, :drop | :link}

  @doc "The Markdown for `html`. See the module documentation for the options."
  @spec from_html(String.t(), [option()]) :: String.t()
  def from_html(html, opts) do
    opts =
      Keyword.validate!(opts, [
        :url,
        content: @default_content,
        skip: [],
        images: :alt,
        media: :drop
      ])

    {:ok, document} = Floki.parse_document(html)

    ctx = %{
      base: URI.parse(Keyword.fetch!(opts, :url)),
      images: opts[:images],
      media: opts[:media],
      ids: ids(document)
    }

    document
    |> root(opts[:content])
    |> Floki.filter_out(Enum.join(@always_skip ++ opts[:skip], ", "))
    |> blocks(ctx)
    |> Enum.join("\n\n")
    |> String.replace(~r/\n{3,}/, "\n\n")
    |> case do
      "" -> ""
      markdown -> markdown <> "\n"
    end
  end

  defp root(document, selectors) do
    Enum.find_value(selectors, document, fn selector ->
      case Floki.find(document, selector) do
        [node | _] -> [node]
        [] -> nil
      end
    end)
  end

  # Every element with an id, for aria-labelledby.
  defp ids(document) do
    document
    |> Floki.find("[id]")
    |> Map.new(fn node -> {node |> Floki.attribute("id") |> List.first(), node} end)
  end

  # Children as a list of Markdown blocks. Runs of inline nodes make one paragraph.
  defp blocks(nodes, ctx) do
    {done, run} =
      Enum.reduce(List.wrap(nodes), {[], []}, fn node, {done, run} ->
        if inline?(node),
          do: {done, [node | run]},
          else: {Enum.reverse(block(node, ctx)) ++ flush(run, ctx) ++ done, []}
      end)

    Enum.reverse(flush(run, ctx) ++ done)
  end

  defp flush([], _ctx), do: []

  defp flush(run, ctx) do
    case run |> Enum.reverse() |> inline_text(ctx) |> tidy() do
      "" -> []
      text -> [text]
    end
  end

  defp inline?(text) when is_binary(text), do: true
  defp inline?({:comment, _}), do: true
  defp inline?({:pi, _, _}), do: true
  defp inline?({:doctype, _, _, _}), do: true
  defp inline?({tag, _attrs, _children}), do: tag in @inline

  defp block({tag, attrs, children}, ctx) do
    case heading_level(tag) do
      nil -> element(tag, attrs, children, ctx)
      level -> heading(level, children, ctx)
    end
  end

  # A heading is one line: its <br>s become spaces.
  defp heading(level, children, ctx) do
    case children |> inline_text(ctx) |> tidy() |> String.replace("  \n", " ") do
      "" -> []
      text -> [String.duplicate("#", level) <> " " <> text]
    end
  end

  defp element("pre", _attrs, children, _ctx) do
    code = children |> plain_text() |> String.trim_leading("\n") |> String.trim_trailing()
    fence = if String.contains?(code, "```"), do: "````", else: "```"
    [fence <> "\n" <> code <> "\n" <> fence]
  end

  defp element(tag, attrs, children, ctx) when tag in ["ul", "ol"],
    do: list(tag, attrs, children, ctx)

  defp element("blockquote", _attrs, children, ctx) do
    case Enum.join(blocks(children, ctx), "\n\n") do
      "" ->
        []

      text ->
        [text |> String.split("\n") |> Enum.map_join("\n", &String.trim_trailing("> " <> &1))]
    end
  end

  defp element("hr", _attrs, _children, _ctx), do: ["---"]

  defp element("dt", _attrs, children, ctx) do
    case children |> inline_text(ctx) |> tidy() do
      "" -> []
      text -> ["**" <> text <> "**"]
    end
  end

  defp element("table", _attrs, children, ctx), do: table(children, ctx)

  defp element(tag, attrs, children, ctx) when tag in @media, do: media(tag, attrs, children, ctx)

  # section, article, div, figure, li, dl, dd, p and the rest: a container.
  defp element(_tag, _attrs, children, ctx), do: blocks(children, ctx)

  defp media(_tag, _attrs, _children, %{media: :drop}), do: []

  defp media(tag, attrs, children, ctx) do
    source =
      attr(attrs, "src") ||
        Enum.find_value(children, fn
          {"source", source_attrs, _} -> attr(source_attrs, "src")
          _other -> nil
        end)

    label = attr(attrs, "aria-label") || labelled_by(attrs, ctx) || "Recording"
    noun = if tag == "video", do: "Video", else: "Audio"
    if source, do: ["[#{noun}: #{label}](#{absolute(source, ctx)})"], else: []
  end

  defp labelled_by(attrs, ctx) do
    with ids when is_binary(ids) <- attr(attrs, "aria-labelledby") do
      ids
      |> String.split()
      |> Enum.map(&Map.get(ctx.ids, &1))
      |> Enum.reject(&is_nil/1)
      |> Enum.map_join(" ", &(&1 |> Floki.text() |> tidy()))
      |> case do
        "" -> nil
        label -> label
      end
    end
  end

  defp list(tag, attrs, children, ctx) do
    start = attrs |> attr("start") |> parse_start()

    items =
      children
      |> Enum.filter(&match?({"li", _, _}, &1))
      |> Enum.with_index()
      |> Enum.map(fn {{"li", _, item}, i} ->
        marker = if tag == "ol", do: "#{start + i}. ", else: "- "

        marker <>
          indent_rest(
            Enum.join(blocks(item, ctx), "\n\n"),
            String.duplicate(" ", String.length(marker))
          )
      end)
      |> Enum.reject(&(String.trim(&1) in ["-", ""] or Regex.match?(~r/^\d+\.\s*$/, &1)))

    cond do
      items == [] -> []
      Enum.any?(items, &String.contains?(&1, "\n\n")) -> [Enum.join(items, "\n\n")]
      true -> [Enum.join(items, "\n")]
    end
  end

  defp parse_start(nil), do: 1

  defp parse_start(value) do
    case Integer.parse(value) do
      {n, _} -> n
      :error -> 1
    end
  end

  defp indent_rest(text, pad) do
    [first | rest] = String.split(text, "\n")
    Enum.join([first | Enum.map(rest, &if(&1 == "", do: "", else: pad <> &1))], "\n")
  end

  defp table(children, ctx) do
    rows =
      children
      |> rows()
      |> Enum.map(fn cells -> Enum.map(cells, &cell(&1, ctx)) end)
      |> Enum.reject(&(&1 == []))

    case rows do
      [] ->
        []

      [header | body] ->
        width = rows |> Enum.map(&length/1) |> Enum.max()
        line = &("| " <> Enum.join(&1 ++ List.duplicate("", width - length(&1)), " | ") <> " |")

        [
          Enum.map_join(
            [line.(header), line.(List.duplicate("---", width)) | Enum.map(body, line)],
            "\n",
            & &1
          )
        ]
    end
  end

  defp rows(nodes) do
    Enum.flat_map(nodes, fn
      {"tr", _, cells} -> [Enum.filter(cells, &match?({tag, _, _} when tag in ["th", "td"], &1))]
      {tag, _, children} when tag in ["thead", "tbody", "tfoot"] -> rows(children)
      _other -> []
    end)
  end

  defp cell({_tag, _attrs, children}, ctx),
    do: children |> inline_text(ctx) |> tidy() |> String.replace("|", "\\|")

  defp inline_text(nodes, ctx), do: Enum.map_join(nodes, &inline(&1, ctx))

  defp inline(text, _ctx) when is_binary(text), do: String.replace(text, ~r/\s+/u, " ")

  defp inline({tag, attrs, children}, ctx) when is_binary(tag),
    do: inline(tag, attrs, children, ctx)

  defp inline(_other, _ctx), do: ""

  defp inline("br", _attrs, _children, _ctx), do: "  \n"

  defp inline("code", _attrs, children, _ctx) do
    code = children |> plain_text() |> String.replace(~r/\s+/u, " ")
    if String.contains?(code, "`"), do: "`` #{code} ``", else: "`#{code}`"
  end

  defp inline(tag, _attrs, children, ctx) when tag in ["strong", "b"],
    do: wrap(inline_text(children, ctx), "**")

  defp inline(tag, _attrs, children, ctx) when tag in ["em", "i"],
    do: wrap(inline_text(children, ctx), "*")

  defp inline("a", attrs, children, ctx) do
    text = children |> inline_text(ctx) |> String.trim()

    case {text, attr(attrs, "href")} do
      {"", _href} -> ""
      {text, nil} -> text
      {text, "#" <> _ = href} -> "[#{text}](#{absolute(href, ctx)})"
      {text, "javascript:" <> _} -> text
      {text, href} -> "[#{text}](#{absolute(href, ctx)})"
    end
  end

  defp inline("img", attrs, _children, ctx), do: image(attrs, ctx)

  defp inline(tag, _attrs, children, ctx) when tag in @inline, do: inline_text(children, ctx)

  # A block inside an inline element: its text, on its own.
  defp inline(_tag, _attrs, children, ctx), do: " " <> inline_text(children, ctx) <> " "

  defp image(_attrs, %{images: :drop}), do: ""

  defp image(attrs, ctx) do
    alt = attrs |> attr("alt") |> Kernel.||("") |> String.trim()
    src = attr(attrs, "src")

    cond do
      is_nil(src) -> ""
      alt == "" and ctx.images == :alt -> ""
      true -> "![#{alt}](#{absolute(src, ctx)})"
    end
  end

  # Keep the spaces outside the markers: `** bold**` is not bold.
  defp wrap(text, marker) do
    case Regex.run(~r/^(\s*)(.*?)(\s*)$/su, text) do
      [_, _lead, "", _trail] -> text
      [_, lead, body, trail] -> lead <> marker <> body <> marker <> trail
    end
  end

  defp plain_text(nodes) do
    Enum.map_join(nodes, fn
      text when is_binary(text) -> text
      {tag, _attrs, children} when is_binary(tag) -> plain_text(children)
      _other -> ""
    end)
  end

  defp tidy(text) do
    text
    |> String.split("  \n")
    |> Enum.map(&(&1 |> String.replace(~r/[ \t\n]+/u, " ") |> String.trim()))
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("  \n")
  end

  defp absolute(href, ctx) do
    ctx.base |> URI.merge(href) |> URI.to_string()
  rescue
    _ -> href
  end

  defp heading_level(<<"h", n>>) when n in ?1..?6, do: n - ?0
  defp heading_level(_tag), do: nil

  defp attr(attrs, name),
    do: Enum.find_value(attrs, fn {key, value} -> if key == name, do: value end)
end
