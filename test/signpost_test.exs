defmodule SignpostTest do
  use ExUnit.Case, async: true

  alias Signpost.TestHosts.UserSite

  import Plug.Conn
  import Plug.Test

  alias Signpost.TestSite

  @markdown "text/markdown; charset=utf-8"

  defp get(path, headers \\ []) do
    headers
    |> Enum.reduce(conn(:get, path), fn {k, v}, conn -> put_req_header(conn, k, v) end)
    |> TestSite.call(TestSite.init([]))
  end

  describe "a page's Markdown address" do
    test "serves the page as Markdown, with a canonical link to the page" do
      conn = get("/about.md")

      assert conn.status == 200
      assert get_resp_header(conn, "content-type") == [@markdown]

      assert get_resp_header(conn, "link") == [
               ~s(<https://www.example.com/about>; rel="canonical")
             ]

      assert conn.resp_body =~ "# About us\n\nWe make [docs](http://www.example.com/docs/start)."
      refute conn.resp_body =~ "Home"
      refute conn.resp_body =~ "©"
    end

    test "/index.md is /, and a * pattern covers the pages below it" do
      assert get("/index.md").resp_body =~ "# Welcome"
      assert get("/docs/start.md").resp_body =~ "```\nmix run\n```"
    end

    test "is Markdown whatever the Accept header says" do
      conn = get("/about.md", [{"accept", "image/png"}])
      assert get_resp_header(conn, "content-type") == [@markdown]
    end

    test "passes through what is not a page whole: not Markdown pages, redirects, 404" do
      assert get("/contact.md").status == 404
      assert get("/docs/private.md").status == 404
      assert get("/docs/moved.md").status == 302
      assert get("/nope.md").status == 404
    end

    test "HEAD gets the headers" do
      conn = :head |> conn("/about.md") |> TestSite.call(TestSite.init([]))
      assert conn.status == 200
      assert get_resp_header(conn, "content-type") == [@markdown]
      assert conn.resp_body == ""
    end
  end

  describe "a page's own address" do
    test "answers Accept: text/markdown with Markdown, varying on Accept" do
      conn = get("/about", [{"accept", "text/markdown"}])

      assert get_resp_header(conn, "content-type") == [@markdown]
      assert get_resp_header(conn, "vary") == ["Accept, Accept-Encoding"]
    end

    test "answers a browser with HTML that links to the Markdown, in a header and in <head>" do
      conn = get("/about", [{"accept", "text/html,application/xhtml+xml,*/*;q=0.8"}])

      assert ["text/html" <> _] = get_resp_header(conn, "content-type")
      assert get_resp_header(conn, "vary") == ["Accept, Accept-Encoding"]

      assert get_resp_header(conn, "link") ==
               [~s(<http://www.example.com/about.md>; rel="alternate"; type="text/markdown")]

      [head, _] = String.split(conn.resp_body, "</head>")

      assert head =~
               ~s(<link rel="alternate" type="text/markdown" href="http://www.example.com/about.md">)

      assert conn.assigns.signpost_markdown_url == "http://www.example.com/about.md"
    end

    test "answers 406 when neither type is acceptable" do
      conn = get("/", [{"accept", "image/png"}])

      assert conn.status == 406
      assert get_resp_header(conn, "vary") == ["Accept, Accept-Encoding"]
    end

    test "with not_acceptable: :html, answers with the HTML instead" do
      opts = Signpost.init(policy: Signpost.TestPolicy, not_acceptable: :html)

      conn =
        conn(:get, "/")
        |> put_req_header("accept", "image/png")
        |> Signpost.call(opts)
        |> put_resp_content_type("text/html")
        |> send_resp(200, "<html><head></head><body></body></html>")

      assert conn.status == 200
      assert conn.resp_body =~ ~s(type="text/markdown")
    end

    test "leaves pages it does not cover alone" do
      conn = get("/contact", [{"accept", "text/markdown"}])

      assert ["text/html" <> _] = get_resp_header(conn, "content-type")
      assert get_resp_header(conn, "link") == []
      refute conn.resp_body =~ "text/markdown"
    end
  end

  describe "Markdown from a function, for a page a JavaScript app renders" do
    test "serves the function's Markdown at the Markdown address and on Accept" do
      for {path, accept, vary} <- [
            {"/app/one.md", "*/*", []},
            {"/app/one", "text/markdown", ["Accept, Accept-Encoding"]}
          ] do
        conn = get(path, [{"accept", accept}])

        assert conn.status == 200
        assert conn.resp_body == "# Story one\n\nWritten in the app.\n"
        assert ["text/markdown; charset=utf-8"] = get_resp_header(conn, "content-type")

        assert get_resp_header(conn, "link") == [
                 ~s(<http://www.example.com/app/one>; rel="canonical")
               ]

        assert get_resp_header(conn, "vary") == vary
        # The page's path and the pattern's named segments, for .md too.
        assert_received {:app_markdown, "www.example.com", "/app/one", %{"id" => "one"}}
      end
    end

    test "the HTML shell still gets the alternate link" do
      conn = get("/app/one")
      assert conn.resp_body =~ ~s(<div id="root"></div>)

      assert [~s(<http://www.example.com/app/one.md>; rel="alternate"; type="text/markdown")] =
               get_resp_header(conn, "link")
    end

    test ":not_found answers 404 at the Markdown address, and leaves the page to the app" do
      assert get("/app/missing.md").status == 404

      conn = get("/app/missing", [{"accept", "text/markdown"}])
      assert conn.resp_body =~ ~s(<div id="root">)
      assert get_resp_header(conn, "vary") == ["Accept, Accept-Encoding"]
    end

    test "any other answer is a mistake, and says so" do
      assert_raise ArgumentError, ~r/returns \{:ok, markdown\} or :not_found, not :oops/, fn ->
        get("/app/bad.md")
      end
    end
  end

  describe "a policy for each host" do
    defp on(host, path, headers \\ []) do
      opts = Signpost.init(policy: {Signpost.TestHosts, :for_conn})

      conn =
        Enum.reduce(headers, %{Plug.Test.conn(:get, path) | host: host}, fn {k, v}, conn ->
          put_req_header(conn, k, v)
        end)

      # The pages without TestSite's own Signpost.
      conn |> Signpost.call(opts) |> then(&if(&1.halted, do: &1, else: TestSite.pages(&1, [])))
    end

    test "each host gets its own robots.txt" do
      assert on("www.example.com", "/robots.txt").resp_body ==
               Signpost.Policy.robots(Signpost.TestPolicy.__signpost__())

      user = on("ana.example.com", "/robots.txt").resp_body
      assert user == Signpost.Policy.robots(UserSite.__signpost__())
      assert user =~ "Content-Signal: search=yes, ai-input=no, ai-train=no"
    end

    test "a user's story, by its own named segment, from the function" do
      conn = on("ana.example.com", "/s1.md")
      assert conn.resp_body == "# Ana's story s1\n"
      assert_received {:app_markdown, "ana.example.com", "/s1", %{"story_id" => "s1"}}

      # The same path on the main site is not a story.
      assert on("www.example.com", "/s1.md").status == 404
    end

    test "a named segment never matches a file, so assets pass through" do
      opts = Signpost.init(policy: {Signpost.TestHosts, :for_conn})

      conn =
        %{Plug.Test.conn(:get, "/favicon.ico") | host: "ana.example.com"}
        |> put_req_header("accept", "image/avif,image/*")
        |> Signpost.call(opts)

      refute conn.halted
      assert conn.status == nil
      assert Map.get(conn.private, :before_send, []) == []
    end

    test "nil leaves a host alone" do
      opts = Signpost.init(policy: {Signpost.TestHosts, :for_conn})

      conn =
        Signpost.call(%{Plug.Test.conn(:get, "/robots.txt") | host: "status.example.com"}, opts)

      refute conn.halted
      assert conn.status == nil
    end
  end

  test "the site's address can come from a function, as the endpoint's" do
    opts = Signpost.init(policy: Signpost.TestPolicy, url: {SignpostTest, :site_url})
    conn = Plug.Test.conn(:get, "/about") |> Signpost.call(opts) |> TestSite.pages([])

    assert [~s(<https://site.example/about.md>; rel="alternate"; type="text/markdown")] =
             get_resp_header(conn, "link")

    assert_raise ArgumentError, ~r/url is a string or/, fn ->
      Signpost.init(policy: Signpost.TestPolicy, url: 42)
    end
  end

  def site_url, do: "https://site.example/"

  describe "the cache time of robots.txt and llms.txt" do
    test "is one hour by default" do
      for path <- ["/robots.txt", "/llms.txt"] do
        assert get_resp_header(get(path), "cache-control") == ["public, max-age=3600"]
      end
    end

    test "is the app's to choose, or to leave to its own plug" do
      for {value, expected} <- [{"public, max-age=300", "public, max-age=300"}, {false, nil}] do
        opts = Signpost.init(policy: Signpost.TestPolicy, cache_control: value)
        conn = Signpost.call(Plug.Test.conn(:get, "/robots.txt"), opts)
        sent = Enum.find_value(conn.resp_headers, fn {k, v} -> k == "cache-control" && v end)
        # Without a value of its own, Plug's default stands.
        if expected, do: assert(sent == expected), else: refute(sent =~ "public")
      end
    end

    test "is a string or false" do
      assert_raise ArgumentError, ~r/cache_control/, fn ->
        Signpost.init(policy: Signpost.TestPolicy, cache_control: 3600)
      end
    end
  end

  describe "X-Robots-Tag" do
    @lines ["noindex, noimageindex", "googlebot: max-snippet:0"]

    test "goes with the page, its Markdown address and the answer on Accept" do
      assert get_resp_header(get("/drafts/one"), "x-robots-tag") == @lines
      assert get_resp_header(get("/drafts/one.md"), "x-robots-tag") == @lines

      markdown = get("/drafts/one", [{"accept", "text/markdown"}])
      assert [@markdown] = get_resp_header(markdown, "content-type")
      assert get_resp_header(markdown, "x-robots-tag") == @lines
    end

    test "goes with every answer on the path, a 404 too" do
      assert get("/drafts/missing").status == 404
      assert get_resp_header(get("/drafts/missing"), "x-robots-tag") == @lines
    end

    test "keeps the app's own" do
      assert get_resp_header(get("/drafts/own-header"), "x-robots-tag") == ["noarchive" | @lines]
    end

    test "is not sent where the policy says nothing" do
      for path <- ["/", "/about", "/about.md", "/stories/one", "/robots.txt"],
          do: assert(get_resp_header(get(path), "x-robots-tag") == [], path)
    end
  end

  test "serves robots.txt from the policy, and llms.txt" do
    robots = get("/robots.txt")
    assert ["text/plain" <> _] = get_resp_header(robots, "content-type")
    assert robots.resp_body == Signpost.Policy.robots(Signpost.TestPolicy.__signpost__())

    llms = get("/llms.txt")
    assert llms.resp_body =~ "# Test Site"
  end

  test "the :url option makes the addresses" do
    opts = Signpost.init(policy: Signpost.TestPolicy, url: "https://example.org/")

    conn =
      conn(:get, "/")
      |> Signpost.call(opts)
      |> put_resp_content_type("text/html")
      |> send_resp(200, "<html><head></head><body><main><h1>Hi</h1></main></body></html>")

    assert get_resp_header(conn, "link") == [
             ~s(<https://example.org/index.md>; rel="alternate"; type="text/markdown")
           ]
  end
end
