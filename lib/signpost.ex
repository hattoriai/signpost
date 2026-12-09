defmodule Signpost do
  @moduledoc """
  Shows AI agents the way through a site: each page as Markdown at the
  same URL, the links that say where that Markdown is, and `robots.txt`
  and `llms.txt` from a policy you state once.

  Put the plug in your endpoint, before the router:

      plug Signpost,
        pages: ["/", "/about", "/pricing", "/docs/*"],
        robots: [
          disallow: ["/admin/"],
          content_signal: [search: true, ai_input: true, ai_train: false],
          ai_training: :deny,
          sitemap: "https://example.com/sitemap.xml"
        ],
        llms_txt: {:priv, :my_app, "llms.txt"}

  For each page, it then:

    * Serves the page as `text/markdown; charset=utf-8` at its Markdown
      address: `/about.md` for `/about`, `/index.md` for `/` and `/docs/`.
      The Markdown is made from the HTML the page renders
      (`Signpost.Markdown`), and carries `Link: <page>; rel="canonical"`.
    * Answers `Accept: text/markdown` at the page's own address with the
      same, by q-value (`Signpost.Negotiation`). A client that accepts
      neither HTML nor Markdown gets 406, or the HTML with
      `not_acceptable: :html`. Both answers carry `Vary: Accept`. The
      User-Agent plays no part.
    * Adds `Link: <…>; rel="alternate"; type="text/markdown"` to the HTML,
      and the same `<link>` inside its `<head>`. Your templates need no
      change. `conn.assigns.signpost_markdown_url` has the address too.

  Only a page rendered whole is changed: a 200 response with an HTML
  body. Redirects, errors, files sent with `send_file/3` and chunked
  responses pass through.

  ## Options

    * `:pages` - the pages, as `Signpost.Paths` patterns, or `:all` for
      every path that looks like a page. Default: `:all`.
    * `:except` - patterns to leave out of `:pages`.
    * `:url` - the site's address, as `"https://example.com"`, for
      absolute links. Default: the request's scheme, host and port.
    * `:content`, `:skip`, `:images`, `:media` - what the Markdown reads
      and leaves out. See `Signpost.Markdown`. Mark an element with
      `data-signpost="skip"` to leave it out of the Markdown.
    * `:not_acceptable` - `:status` (the default) answers 406 when the
      client accepts neither type; `:html` answers with the HTML.
    * `:head_link` - whether to add the `<link>` to the HTML's `<head>`.
      Default: `true`.
    * `:robots` - serve `/robots.txt` from a policy: options of
      `Signpost.Robots.render/1`, or `{module, function, args}` that
      returns them (read on each request). Default: nil, the plug leaves
      `/robots.txt` alone.
    * `:llms_txt` - serve `/llms.txt`: its text, `{:file, path}`,
      `{:priv, app, path}` (read on each request), or nil (the default).

  The endpoint must render a page's HTML in the same process (as Phoenix
  does). Put the plug after `Plug.Head` and the session, and before the
  router. Behind a CDN that ignores `Vary: Accept`, do not cache pages by
  URL alone, or the CDN serves one answer to both kinds of client.
  """

  @behaviour Plug

  import Plug.Conn

  alias Signpost.Negotiation
  alias Signpost.Paths

  @defaults [
    pages: :all,
    except: [],
    url: nil,
    content: ["main", "article", "body"],
    skip: [],
    images: :alt,
    media: :drop,
    not_acceptable: :status,
    head_link: true,
    robots: nil,
    llms_txt: nil
  ]

  @impl Plug
  def init(opts) do
    opts = Keyword.validate!(opts, @defaults)

    robots =
      case opts[:robots] do
        robots when is_list(robots) -> Signpost.Robots.render(robots)
        other -> other
      end

    opts |> Map.new() |> Map.put(:robots, robots)
  end

  @impl Plug
  def call(%Plug.Conn{method: method} = conn, opts) when method in ["GET", "HEAD"] do
    path = conn.request_path

    cond do
      path == "/robots.txt" and opts.robots != nil ->
        text(conn, robots(opts.robots))

      path == "/llms.txt" and opts.llms_txt != nil ->
        text(conn, llms_txt(opts.llms_txt))

      page = markdown_page(path, opts) ->
        conn |> serve_page(page, opts) |> as_markdown(opts, vary?: false)

      Paths.page?(path, opts.pages, opts.except) ->
        negotiate(conn, path, opts)

      true ->
        conn
    end
  end

  def call(conn, _opts), do: conn

  @doc "The Markdown address of the page `conn` asks for, as an absolute URL."
  @spec markdown_url(Plug.Conn.t(), map() | keyword()) :: String.t()
  def markdown_url(conn, opts \\ %{}) do
    base_url(conn, Map.new(opts)) <> Paths.markdown_path(conn.request_path)
  end

  defp markdown_page(path, opts) do
    with page when is_binary(page) <- Paths.page_path(path),
         true <- Paths.page?(page, opts.pages, opts.except) do
      page
    else
      _ -> nil
    end
  end

  defp negotiate(conn, path, opts) do
    case conn |> get_req_header("accept") |> Enum.join(",") |> Negotiation.negotiate() do
      :markdown -> conn |> serve_page(path, opts) |> as_markdown(opts, vary?: true)
      :html -> as_html(conn, path, opts)
      nil when opts.not_acceptable == :html -> as_html(conn, path, opts)
      nil -> not_acceptable(conn)
    end
  end

  # The app renders the page, asked for as HTML and whole; the Markdown is
  # made from it before it is sent.
  defp serve_page(conn, page, opts) do
    %{conn | request_path: page, path_info: String.split(page, "/", trim: true)}
    |> put_req_header("accept", "text/html")
    |> delete_req_header("if-none-match")
    |> delete_req_header("if-modified-since")
    |> assign(:signpost_markdown_url, base_url(conn, opts) <> Paths.markdown_path(page))
  end

  defp as_markdown(conn, opts, vary?: vary?) do
    register_before_send(conn, fn conn ->
      if whole_html?(conn) do
        html = IO.iodata_to_binary(conn.resp_body)
        page_url = base_url(conn, opts) <> conn.request_path

        markdown =
          Signpost.Markdown.from_html(html,
            url: page_url,
            content: opts.content,
            skip: opts.skip,
            images: opts.images,
            media: opts.media
          )

        %{conn | resp_body: markdown}
        |> put_resp_content_type("text/markdown")
        |> put_resp_header("link", ~s(<#{canonical(html, page_url)}>; rel="canonical"))
        |> delete_resp_header("etag")
        |> delete_resp_header("last-modified")
        |> then(&if(vary?, do: add_vary(&1), else: &1))
      else
        conn
      end
    end)
  end

  defp as_html(conn, path, opts) do
    url = base_url(conn, opts) <> Paths.markdown_path(path)

    conn
    |> assign(:signpost_markdown_url, url)
    |> register_before_send(fn conn ->
      cond do
        whole_html?(conn) ->
          conn
          |> add_vary()
          |> prepend_resp_headers([{"link", ~s(<#{url}>; rel="alternate"; type="text/markdown")}])
          |> then(&if(opts.head_link, do: put_head_link(&1, url), else: &1))

        conn.status == 304 ->
          add_vary(conn)

        true ->
          conn
      end
    end)
  end

  defp not_acceptable(conn) do
    conn
    |> put_resp_content_type("text/plain")
    |> add_vary()
    |> send_resp(406, "Not Acceptable: this page is available as text/html and text/markdown.\n")
    |> halt()
  end

  defp whole_html?(conn) do
    conn.status == 200 and (is_binary(conn.resp_body) or is_list(conn.resp_body)) and
      Enum.any?(get_resp_header(conn, "content-type"), &String.starts_with?(&1, "text/html"))
  end

  # The <link> before </head>, unless the page has one already.
  defp put_head_link(conn, url) do
    html = IO.iodata_to_binary(conn.resp_body)

    if Regex.match?(~r/<link[^>]+type=["']?text\/markdown/i, head(html)) do
      %{conn | resp_body: html}
    else
      tag = ~s(<link rel="alternate" type="text/markdown" href="#{escape(url)}">)
      %{conn | resp_body: Regex.replace(~r/<\/head>/i, html, tag <> "</head>", global: false)}
    end
  end

  defp head(html) do
    case :binary.match(String.downcase(html), "</head>") do
      {at, _} -> binary_part(html, 0, at)
      :nomatch -> ""
    end
  end

  defp escape(url), do: url |> Plug.HTML.html_escape_to_iodata() |> IO.iodata_to_binary()

  # One Vary line with Accept and Accept-Encoding. A server that compresses
  # (Bandit, Cowboy) adds its own `vary: accept-encoding` line unless one is
  # there, and some HTTP clients keep only one of two lines of a name.
  defp add_vary(conn) do
    existing =
      conn
      |> get_resp_header("vary")
      |> Enum.flat_map(&String.split(&1, ","))
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

    tokens =
      Enum.reduce(["Accept", "Accept-Encoding"], existing, fn token, tokens ->
        if Enum.any?(tokens, &(String.downcase(&1) == String.downcase(token))),
          do: tokens,
          else: tokens ++ [token]
      end)

    put_resp_header(conn, "vary", Enum.join(tokens, ", "))
  end

  # The canonical address the page declares, else its own.
  defp canonical(html, page_url) do
    with {:ok, document} <- Floki.parse_document(html),
         [href | _] <-
           document |> Floki.find(~s(link[rel="canonical"])) |> Floki.attribute("href") do
      URI.merge(page_url, href) |> URI.to_string()
    else
      _ -> page_url
    end
  end

  defp base_url(_conn, %{url: url}) when is_binary(url), do: String.trim_trailing(url, "/")

  defp base_url(conn, _opts) do
    port =
      case {conn.scheme, conn.port} do
        {:https, 443} -> ""
        {:http, 80} -> ""
        {_, port} -> ":#{port}"
      end

    "#{conn.scheme}://#{conn.host}#{port}"
  end

  defp text(conn, body) do
    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(200, body)
    |> halt()
  end

  defp robots({module, function, args}), do: Signpost.Robots.render(apply(module, function, args))
  defp robots(text) when is_binary(text), do: text

  defp llms_txt({:file, path}), do: File.read!(path)

  defp llms_txt({:priv, app, path}),
    do: app |> :code.priv_dir() |> Path.join(path) |> File.read!()

  defp llms_txt(text) when is_binary(text), do: text
end
