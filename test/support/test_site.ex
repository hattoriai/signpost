defmodule Signpost.TestPolicy do
  @moduledoc false
  use Signpost.Policy

  defaults search: true, ai_input: true, ai_train: false

  path "/", markdown: true
  path "/about", markdown: true
  path "/docs/*", markdown: true, ai_train: true, examples: ["/docs/start"]
  path "/docs/private", markdown: false
  path "/stories/*", ai_input: false, examples: ["/stories/one"]

  # Crawled, but kept out of search results, and short in Google's.
  path "/drafts/*",
    index: false,
    markdown: true,
    robots_tag: ["noimageindex", "googlebot: max-snippet:0"],
    examples: ["/drafts/one"]

  path "/app/:id", markdown: {Signpost.TestSite.AppMarkdown, :render}, examples: ["/app/one"]
  disallow "/admin/*"

  sitemap "http://www.example.com/sitemap.xml"
  markdown skip: ["footer"]

  llms_txt """
  # Test Site

  > A site for Signpost's tests.

  ## Pages

  - [Home](http://www.example.com/index.md): what the site is
  """
end

defmodule Signpost.TestSite.AppMarkdown do
  @moduledoc false
  # The Markdown of pages a JavaScript app renders, from the data.

  def render(conn) do
    send(self(), {:app_markdown, conn.host, conn.request_path, conn.path_params})

    case {conn.host, conn.path_params} do
      {_host, %{"id" => "one"}} -> {:ok, "# Story one\n\nWritten in the app.\n"}
      {_host, %{"id" => "bad"}} -> :oops
      {"ana.example.com", %{"story_id" => id}} -> {:ok, "# Ana's story #{id}\n"}
      _missing -> :not_found
    end
  end
end

defmodule Signpost.TestHosts do
  @moduledoc false
  # A policy for each host: the main site, a site for each user, and a
  # host Signpost leaves alone.

  defmodule UserSite do
    @moduledoc false
    use Signpost.Policy

    defaults search: true, ai_input: false, ai_train: false

    path "/", ai_input: true, markdown: true

    path "/:story_id",
      ai_input: true,
      markdown: {Signpost.TestSite.AppMarkdown, :render},
      examples: ["/s1"]
  end

  def for_conn(%Plug.Conn{host: "www.example.com"}), do: Signpost.TestPolicy
  def for_conn(%Plug.Conn{host: "status.example.com"}), do: nil
  def for_conn(_conn), do: UserSite
end

defmodule Signpost.TestSite do
  @moduledoc false
  # A site as an endpoint serves it: Signpost in front, then the pages.

  use Plug.Builder

  plug Plug.Head
  plug Signpost, policy: Signpost.TestPolicy
  plug :pages

  # A user's site: each story is a JavaScript app.
  def pages(%Plug.Conn{host: "ana.example.com", path_info: [_story_id]} = conn, _opts),
    do: app_shell(conn)

  def pages(%Plug.Conn{path_info: ["drafts" | rest]} = conn, _opts), do: drafts(conn, rest)

  def pages(conn, _opts) do
    case conn.path_info do
      [] ->
        html(conn, "Home", "<h1>Welcome</h1>" <> filler())

      ["about"] ->
        html(
          conn,
          "About",
          ~s(<h1>About us</h1><p>We make <a href="/docs/start">docs</a>.</p>) <> filler()
        )

      ["app" | _rest] ->
        app_shell(conn)

      ["docs" | rest] ->
        docs(conn, rest)

      ["stories", "one"] ->
        html(conn, "One", "<h1>A story</h1>" <> filler())

      ["contact"] ->
        html(conn, "Contact", "<h1>Contact</h1>")

      ["sitemap.xml"] ->
        sitemap(conn)

      _other ->
        send_resp(conn, 404, "Not found")
    end
  end

  defp docs(conn, ["start"]),
    do: html(conn, "Start", "<h1>Start</h1><pre>mix run</pre>" <> filler())

  defp docs(conn, ["guide"]), do: html(conn, "Guide", "<h1>Guide</h1>" <> filler())
  defp docs(conn, ["private"]), do: html(conn, "Private", "<h1>Private</h1>")

  defp docs(conn, ["moved"]),
    do: conn |> put_resp_header("location", "/docs/start") |> send_resp(302, "")

  defp docs(conn, _other), do: send_resp(conn, 404, "Not found")

  defp drafts(conn, ["one"]), do: html(conn, "Draft", "<h1>A draft</h1>" <> filler())

  defp drafts(conn, ["own-header"]) do
    conn
    |> put_resp_header("x-robots-tag", "noarchive")
    |> html("Draft", "<h1>A draft with its own header</h1>" <> filler())
  end

  defp drafts(conn, _other), do: send_resp(conn, 404, "Not found")

  # What a React app's route sends: no content until JavaScript runs.
  defp app_shell(conn) do
    body = """
    <!DOCTYPE html>
    <html lang="en">
      <head><meta charset="utf-8"><title>App</title><script defer src="/app.js"></script></head>
      <body><div id="root"></div></body>
    </html>
    """

    conn |> put_resp_content_type("text/html") |> send_resp(200, body)
  end

  defp sitemap(conn) do
    urls = ~w(/ /about /docs/start /docs/guide /stories/one)
    locs = Enum.map_join(urls, "", &"<url><loc>http://www.example.com#{&1}</loc></url>")

    conn
    |> put_resp_content_type("application/xml")
    |> send_resp(200, ~s(<?xml version="1.0"?><urlset>#{locs}</urlset>))
  end

  defp html(conn, title, main) do
    body = """
    <!DOCTYPE html>
    <html lang="en">
      <head>
        <meta charset="utf-8">
        <title>#{title}</title>
        <meta name="description" content="The #{title} page.">
        <link rel="canonical" href="https://www.example.com#{conn.request_path}">
      </head>
      <body>
        <nav><a href="/">Home</a></nav>
        <main>#{main}</main>
        <footer>© Test Site</footer>
      </body>
    </html>
    """

    conn |> put_resp_content_type("text/html") |> send_resp(200, body)
  end

  defp filler do
    "<p>" <> String.duplicate("Signpost shows agents the way through a site. ", 6) <> "</p>"
  end
end
