defmodule Signpost.MarkdownTest do
  use ExUnit.Case, async: true

  alias Signpost.Markdown

  defp md(main, opts \\ []) do
    html =
      "<html><head><title>T</title></head><body><nav>Menu</nav><main>#{main}</main></body></html>"

    Markdown.from_html(html, Keyword.put_new(opts, :url, "https://example.com/help"))
  end

  test "headings, paragraphs, emphasis and absolute links" do
    assert md(
             ~s(<h1>Help</h1><p>Read <a href="/pricing">the <em>plan</em></a>, <strong>now</strong>.</p>)
           ) ==
             "# Help\n\nRead [the *plan*](https://example.com/pricing), **now**.\n"
  end

  test "a heading's line breaks become spaces" do
    assert md("<h1>Your photography<br>deserves <em>this</em>.</h1>") ==
             "# Your photography deserves *this*.\n"
  end

  test "lists, blocks inside items, and numbered lists that start elsewhere" do
    assert md(
             ~s(<ul><li>One</li><li>Two</li></ul><ol start="3"><li><h3>Step</h3><p>Do it</p></li></ol>)
           ) ==
             "- One\n- Two\n\n3. ### Step\n\n   Do it\n"
  end

  test "code, quotes, definitions and tables" do
    assert md("<p>Run <code>mix test</code></p><pre>a &lt; b\n  c</pre>") ==
             "Run `mix test`\n\n```\na < b\n  c\n```\n"

    assert md("<blockquote><p>Quiet</p></blockquote>") == "> Quiet\n"
    assert md("<dl><dt>Plan</dt><dd>One</dd></dl>") == "**Plan**\n\nOne\n"

    assert md(
             "<table><tr><th>Plan</th><th>Price</th></tr><tr><td>One</td><td>9 | 90</td></tr></table>"
           ) ==
             "| Plan | Price |\n| --- | --- |\n| One | 9 \\| 90 |\n"
  end

  test "leaves out navigation, forms, scripts, hidden parts and data-signpost=skip" do
    html = """
    <h2>Shown</h2>
    <form><input name="email"><button>Join</button></form>
    <script>alert(1)</script>
    <p hidden>Hidden</p><p aria-hidden="true">Decoration</p>
    <section data-signpost="skip"><h2>Featured</h2></section>
    """

    assert md(html) == "## Shown\n"
  end

  test ":skip takes more selectors" do
    assert md(~s(<h2>Shown</h2><aside class="ad">Buy</aside>), skip: [".ad"]) == "## Shown\n"
  end

  test "images: with alt text by default, all of them, or none" do
    html = ~s(<p><img src="/a.jpg" alt="A harbour"><img src="/b.jpg" alt=""></p>)

    assert md(html) == "![A harbour](https://example.com/a.jpg)\n"

    assert md(html, images: :link) ==
             "![A harbour](https://example.com/a.jpg)![](https://example.com/b.jpg)\n"

    assert md(html, images: :drop) == ""
  end

  test "video: left out by default, or a link with its label" do
    html = ~s(<h3 id="t">The editor</h3><video aria-labelledby="t"><source src="/v.mp4"></video>)

    assert md(html) == "### The editor\n"

    assert md(html, media: :link) ==
             "### The editor\n\n[Video: The editor](https://example.com/v.mp4)\n"
  end

  test ":content chooses the part of the page; without one, <body>" do
    html = ~s(<body><div class="doc"><h1>Doc</h1></div><p>Other</p></body>)

    assert Markdown.from_html(html, url: "https://example.com/", content: [".doc"]) == "# Doc\n"
    assert Markdown.from_html(html, url: "https://example.com/") == "# Doc\n\nOther\n"
  end
end
