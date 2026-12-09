defmodule Signpost.TestSite do
  @moduledoc false
  # A site as an endpoint serves it: Signpost in front, then the pages.

  use Plug.Builder

  @llms_txt """
  # Test Site

  > A site for Signpost's tests.

  ## Pages

  - [Home](http://www.example.com/index.md): what the site is
  """

  plug(Plug.Head)

  plug(Signpost,
    pages: ["/", "/about", "/docs/*"],
    except: ["/docs/private"],
    skip: ["footer"],
    robots: [
      disallow: ["/admin/"],
      content_signal: [search: true, ai_input: true, ai_train: false],
      ai_training: :deny,
      sitemap: "http://www.example.com/sitemap.xml"
    ],
    llms_txt: @llms_txt
  )

  plug(:pages)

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

      ["docs", "start"] ->
        html(conn, "Start", "<h1>Start</h1><pre>mix run</pre>" <> filler())

      ["docs", "private"] ->
        html(conn, "Private", "<h1>Private</h1>")

      ["docs", "moved"] ->
        conn |> put_resp_header("location", "/docs/start") |> send_resp(302, "")

      ["contact"] ->
        html(conn, "Contact", "<h1>Contact</h1>")

      _other ->
        send_resp(conn, 404, "Not found")
    end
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
