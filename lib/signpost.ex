defmodule Signpost do
  @moduledoc """
  Shows AI agents the way through a site: each page as Markdown at the
  same URL, the links that say where that Markdown is, and `robots.txt`
  and `llms.txt` from one policy (`Signpost.Policy`).

  Put the plug in your endpoint, after `Plug.Head` and the session, and
  before the router:

      plug Signpost, policy: MyAppWeb.AgentPolicy

  For each path the policy serves as Markdown (`markdown: true`), it then:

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

  And it serves `/robots.txt` (`Signpost.Policy.robots/1`) and, when the
  policy names one, `/llms.txt`.

  For each path with `index: false` or `robots_tag:`, it sends
  `X-Robots-Tag` with every answer: the page's, whatever its status, and
  its Markdown's (`Signpost.Policy.robots_tag/2`). An `X-Robots-Tag` the
  app sends itself is kept.

  Only a page rendered whole is changed: a 200 response with an HTML
  body. Redirects, errors, files sent with `send_file/3` and chunked
  responses pass through.

  ## Options

    * `:policy` - a module that uses `Signpost.Policy`, a
      `%Signpost.Policy{}`, or `{module, function}` for a policy that
      depends on the request. Required. See "A policy for each host".
    * `:url` - the site's address, for absolute links: a string, as
      `"https://example.com"`, or `{module, function}`, called with no
      arguments on each request, as `{MyAppWeb.Endpoint, :url}`. Default:
      the request's scheme, host and port.
    * `:not_acceptable` - `:status` (the default) answers 406 when the
      client accepts neither type; `:html` answers with the HTML.
    * `:head_link` - whether to add the `<link>` to the HTML's `<head>`.
      Default: `true`.
    * `:robots` - whether to serve `/robots.txt` from the policy.
      Default: `true`. Set it to `false` to serve your own.
    * `:cache_control` - the `Cache-Control` of `/robots.txt` and
      `/llms.txt`. Default: `"public, max-age=3600"`. A string replaces
      it; `false` sends none, for an app whose own plug sets it.

  ## A policy for each host

  An app that serves more than one site, such as a subdomain for each
  user, may need a policy for each: other pages, other rules, another
  `robots.txt`. Give a function, called with the `conn`:

      plug Signpost, policy: {MyAppWeb.AgentPolicy, :for_conn}

      def for_conn(%Plug.Conn{host: "example.com"}), do: MyAppWeb.AgentPolicy.Main
      def for_conn(_conn), do: MyAppWeb.AgentPolicy.UserSite

  It returns a policy module, a `%Signpost.Policy{}`, or `nil`, for a
  host where Signpost does nothing. Check each with
  `Signpost.Test.assert_policy(Endpoint, Policy, host: "...")`.

  ## Web servers and caches

  `/robots.txt` and `/llms.txt` keep the same address when they change,
  so they cannot be fingerprinted as assets are: the cache time is the
  longest time a crawler can read the old policy after a deploy. The
  default, one hour, keeps them cheap to serve and a change quick to
  arrive. A CDN may keep its own copy longer, by its own rules: purge
  both paths after a change to the policy. Crawlers keep a copy too;
  Google keeps robots.txt for up to a day.

  Signpost sends one `Vary: Accept, Accept-Encoding` line. Bandit and
  Cowboy then see `Accept-Encoding` already there when they compress, and
  add no second line, which some HTTP clients would read in place of the
  first. Behind a CDN that ignores `Vary: Accept`, do not cache pages by
  URL alone, or the CDN serves one answer to both kinds of client.
  """

  @behaviour Plug

  import Plug.Conn

  alias Signpost.Negotiation
  alias Signpost.Paths

  @defaults [
    policy: nil,
    url: nil,
    not_acceptable: :status,
    head_link: true,
    robots: true,
    cache_control: "public, max-age=3600"
  ]

  @impl Plug
  def init(opts) do
    opts = Keyword.validate!(opts, @defaults)

    case opts[:url] do
      nil -> :ok
      url when is_binary(url) -> :ok
      {module, function} when is_atom(module) and is_atom(function) -> :ok
      other -> raise ArgumentError, "url is a string or {module, function}, not #{inspect(other)}"
    end

    unless opts[:cache_control] == false or is_binary(opts[:cache_control]),
      do:
        raise(
          ArgumentError,
          "cache_control is a Cache-Control value or false, not #{inspect(opts[:cache_control])}"
        )

    unless opts[:policy],
      do:
        raise(
          ArgumentError,
          "Signpost needs a policy: plug Signpost, policy: MyAppWeb.AgentPolicy"
        )

    Map.new(opts)
  end

  @impl Plug
  def call(%Plug.Conn{method: method} = conn, opts) when method in ["GET", "HEAD"] do
    case policy_for(opts.policy, conn) do
      nil -> conn
      policy -> serve(conn, Map.put(opts, :policy, policy))
    end
  end

  def call(conn, _opts), do: conn

  defp policy_for({module, function}, conn) do
    case apply(module, function, [conn]) do
      nil -> nil
      policy -> Signpost.Policy.fetch(policy)
    end
  end

  defp policy_for(policy, _conn), do: Signpost.Policy.fetch(policy)

  defp serve(conn, %{policy: policy} = opts) do
    path = conn.request_path

    cond do
      path == "/robots.txt" and opts.robots ->
        text(conn, Signpost.Policy.robots(policy), opts)

      path == "/llms.txt" and policy.llms_txt != nil ->
        text(conn, llms_txt_text(policy.llms_txt), opts)

      page = markdown_page(path, policy) ->
        conn |> put_robots_tag(page, policy) |> serve_markdown(page, opts, false)

      Signpost.Policy.markdown?(policy, path) ->
        conn |> put_robots_tag(path, policy) |> negotiate(path, opts)

      true ->
        put_robots_tag(conn, path, policy)
    end
  end

  # X-Robots-Tag on every answer for the page, before it is sent, after
  # any the app sends itself.
  defp put_robots_tag(conn, page, policy) do
    case Signpost.Policy.robots_tag(policy, page) do
      [] ->
        conn

      lines ->
        register_before_send(conn, &add_robots_tag(&1, lines))
    end
  end

  defp add_robots_tag(conn, lines) do
    existing = get_resp_header(conn, "x-robots-tag")
    new = for line <- lines, line not in existing, do: {"x-robots-tag", line}
    %{conn | resp_headers: conn.resp_headers ++ new}
  end

  @doc "The Markdown address of the page `conn` asks for, as an absolute URL."
  @spec markdown_url(Plug.Conn.t(), map() | keyword()) :: String.t()
  def markdown_url(conn, opts \\ %{}) do
    base_url(conn, Map.new(opts)) <> Paths.markdown_path(conn.request_path)
  end

  defp markdown_page(path, policy) do
    with page when is_binary(page) <- Paths.page_path(path),
         true <- Signpost.Policy.markdown?(policy, page) do
      page
    else
      _ -> nil
    end
  end

  defp negotiate(conn, path, opts) do
    case conn |> get_req_header("accept") |> Enum.join(",") |> Negotiation.negotiate() do
      :markdown -> serve_markdown(conn, path, opts, true)
      :html -> as_html(conn, path, opts)
      nil when opts.not_acceptable == :html -> as_html(conn, path, opts)
      nil -> not_acceptable(conn)
    end
  end

  defp serve_markdown(conn, page, opts, vary?) do
    case Signpost.Policy.markdown_source(opts.policy, page) do
      :html -> conn |> serve_page(page, opts) |> as_markdown(opts, vary?: vary?)
      {module, function} -> from_function(conn, page, {module, function}, opts, vary?)
    end
  end

  # The page's Markdown, from the app's function. :not_found answers 404 at
  # the Markdown address, and leaves the page's own address to the app.
  defp from_function(conn, page, {module, function}, opts, vary?) do
    page_conn = %{
      conn
      | request_path: page,
        path_info: String.split(page, "/", trim: true),
        path_params: Signpost.Policy.params(opts.policy, page)
    }

    case apply(module, function, [page_conn]) do
      {:ok, markdown} when is_binary(markdown) ->
        conn
        |> put_resp_content_type("text/markdown")
        |> put_resp_header("link", ~s(<#{base_url(conn, opts) <> page}>; rel="canonical"))
        |> then(&if(vary?, do: add_vary(&1), else: &1))
        |> send_resp(200, markdown)
        |> halt()

      :not_found when vary? ->
        add_vary(conn)

      :not_found ->
        conn |> send_resp(404, "Not found") |> halt()

      other ->
        raise ArgumentError,
              "#{inspect(module)}.#{function}/1 returns {:ok, markdown} or :not_found, not #{inspect(other)}"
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
      if whole_html?(conn), do: to_markdown(conn, opts, vary?), else: conn
    end)
  end

  defp to_markdown(conn, opts, vary?) do
    html = IO.iodata_to_binary(conn.resp_body)
    page_url = base_url(conn, opts) <> conn.request_path

    markdown =
      Signpost.Markdown.from_html(html, Keyword.put(opts.policy.markdown, :url, page_url))

    %{conn | resp_body: markdown}
    |> put_resp_content_type("text/markdown")
    |> put_resp_header("link", ~s(<#{canonical(html, page_url)}>; rel="canonical"))
    |> delete_resp_header("etag")
    |> delete_resp_header("last-modified")
    |> then(&if(vary?, do: add_vary(&1), else: &1))
  end

  defp as_html(conn, path, opts) do
    url = base_url(conn, opts) <> Paths.markdown_path(path)

    conn
    |> assign(:signpost_markdown_url, url)
    |> register_before_send(&with_alternate(&1, url, opts))
  end

  defp with_alternate(conn, url, opts) do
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

  defp base_url(_conn, %{url: {module, function}}),
    do: module |> apply(function, []) |> String.trim_trailing("/")

  defp base_url(conn, _opts) do
    port =
      case {conn.scheme, conn.port} do
        {:https, 443} -> ""
        {:http, 80} -> ""
        {_, port} -> ":#{port}"
      end

    "#{conn.scheme}://#{conn.host}#{port}"
  end

  defp put_cache_control(conn, false), do: conn
  defp put_cache_control(conn, value), do: put_resp_header(conn, "cache-control", value)

  defp text(conn, body, opts) do
    conn
    |> put_cache_control(opts.cache_control)
    |> put_resp_content_type("text/plain")
    |> send_resp(200, body)
    |> halt()
  end

  @doc false
  # The text of an llms_txt source; for the plug and mix signpost.check.
  def llms_txt_text({:file, path}), do: File.read!(path)

  def llms_txt_text({:priv, app, path}),
    do: app |> :code.priv_dir() |> Path.join(path) |> File.read!()

  def llms_txt_text(text) when is_binary(text), do: text
end
