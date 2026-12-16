defmodule Signpost.CheckTest do
  use ExUnit.Case, async: true

  alias Signpost.Check

  defmodule HostSite do
    @moduledoc false
    use Plug.Builder
    plug Signpost, policy: {Signpost.TestHosts, :for_conn}
    plug Signpost.TestSite
  end

  alias Signpost.TestPolicy
  alias Signpost.TestSite

  defmodule Bare do
    @moduledoc false
    # A site with none of it: a page rendered in JavaScript, nothing else.
    use Plug.Builder
    plug(:page)

    def page(%{request_path: "/"} = conn, _opts) do
      conn
      |> put_resp_content_type("text/html")
      |> send_resp(
        200,
        ~S|<html><head></head><body><div id="app"></div><script>render()</script></body></html>|
      )
    end

    def page(conn, _opts), do: send_resp(conn, 404, "Not found")
  end

  defp by_rule(results), do: Map.new(results, &{&1.rule, &1})

  test "without the policy, the robots rule fails where the site blocks training on purpose" do
    results = TestSite |> Signpost.Test.check("/about") |> by_rule()

    for rule <- Check.rules() -- [:robots] do
      assert results[rule].status == :pass, "#{rule}: #{results[rule].detail}"
    end

    # It turns the training crawlers away, so the check fails, as it should.
    assert results[:robots].status == :fail
    assert results[:robots].detail =~ "GPTBot"
    assert results[:robots].detail =~ "ClaudeBot"
    refute results[:robots].detail =~ "Claude-SearchBot"
  end

  test "with the policy, every rule passes: robots.txt does what the policy says" do
    results = TestSite |> Signpost.Test.check("/about", policy: TestPolicy) |> by_rule()

    for rule <- Check.rules(),
        do: assert(results[rule].status == :pass, "#{rule}: #{results[rule].detail}")
  end

  test "with the policy, a page not served as Markdown skips the Markdown rules" do
    results = TestSite |> Signpost.Test.check("/stories/one", policy: TestPolicy) |> by_rule()

    assert results[:robots].status == :pass
    assert results[:link_tag].status == :skip
    assert results[:markdown_url].status == :skip
  end

  test "with the policy, robots.txt that blocks what the policy allows fails" do
    fetch = fn
      :get, "http://x.test/robots.txt", _ ->
        {:ok, %{status: 200, headers: [], body: "User-agent: *\nDisallow: /\n"}}

      _method, _url, _headers ->
        {:ok, %{status: 200, headers: [], body: "<html></html>"}}
    end

    assert [%{status: :fail, detail: detail}] =
             Check.run("http://x.test/about", fetch: fetch, only: [:robots], policy: TestPolicy)

    assert detail =~ "OAI-SearchBot is blocked"
  end

  test "with the policy, an empty HTML shell only warns where a function gives the Markdown" do
    results = TestSite |> Signpost.Test.check("/app/one", policy: TestPolicy) |> by_rule()

    assert results[:server_html].status == :warn
    assert results[:server_html].detail =~ "Signpost.TestSite.AppMarkdown.render/1"
    assert results[:markdown_url].status == :pass
    assert results[:negotiation].status == :pass
    assert Check.passed?(Map.values(results))

    # Without the policy, the shell fails, as on the live checker.
    assert (TestSite |> Signpost.Test.check("/app/one") |> by_rule())[:server_html].status ==
             :fail
  end

  test "assert_policy/3 holds each host to its own policy" do
    Signpost.Test.assert_policy(HostSite, Signpost.TestHosts.UserSite,
      host: "ana.example.com",
      skip: [:llms_txt]
    )
  end

  test "assert_policy/3 checks every page the policy names, examples and sitemap" do
    results = Signpost.Test.assert_policy(TestSite, TestPolicy)

    assert Map.keys(results) |> Enum.sort() ==
             ~w(/ /about /app/one /docs/guide /docs/private /docs/start /drafts/one /stories/one)
  end

  test "assert_agent_readable/3 passes with the policy's rule skipped" do
    Signpost.Test.assert_agent_readable(TestSite, "/", skip: [:robots])
  end

  test "assert_agent_readable/3 says what fails, and how to fix it" do
    error =
      assert_raise ExUnit.AssertionError, fn ->
        Signpost.Test.assert_agent_readable(Bare, "/")
      end

    assert error.message =~ "server_html"
    assert error.message =~ "fix:"
  end

  test "a bare site fails all but robots (it has none) and its small read budget" do
    results = Bare |> Signpost.Test.check("/") |> by_rule()

    assert results[:robots].status == :pass
    assert results[:read_budget].status == :pass
    # It says no noindex, so nothing contradicts it.
    assert results[:indexing].status == :pass

    for rule <- Check.rules() -- [:robots, :read_budget, :indexing],
        do: assert(results[rule].status == :fail, "#{rule} should fail")
  end

  describe "indexing" do
    # One page, and a robots.txt, as given.
    defp site(page_headers, head, robots \\ "User-agent: *\nAllow: /\n") do
      fn
        :get, "http://x.test/robots.txt", _ ->
          {:ok, %{status: 200, headers: [], body: robots}}

        _method, _url, _headers ->
          body = "<html><head>#{head}</head><body><main><h1>Page</h1></main></body></html>"

          {:ok,
           %{status: 200, headers: [{"content-type", "text/html"} | page_headers], body: body}}
      end
    end

    defp indexing(fetch, path, opts \\ []) do
      [result] = Check.run("http://x.test" <> path, [fetch: fetch, only: [:indexing]] ++ opts)
      result
    end

    @noindex_meta ~s(<meta name="robots" content="noindex">)
    @policy Signpost.Policy.new(
              defaults: [search: true, ai_input: true, ai_train: false],
              paths: [
                {"/drafts/*", index: false, robots_tag: ["googlebot: max-snippet:0"]},
                {"/admin/*", search: false}
              ]
            )

    test "the test site's drafts send what the policy says, and pass" do
      result = TestSite |> Signpost.Test.check("/drafts/one", policy: TestPolicy) |> by_rule()
      assert result[:indexing].status == :pass
      assert result[:indexing].detail =~ "says noindex, and crawlers may fetch it"
    end

    test "a noindex that robots.txt hides is a warning, with a policy or without" do
      fetch = site([], @noindex_meta, "User-agent: *\nDisallow: /admin/\n")

      for opts <- [[], [policy: @policy]] do
        result = indexing(fetch, "/admin/users", opts)
        assert result.status == :warn
        assert result.detail =~ "robots.txt keeps crawlers from fetching it"
      end

      assert indexing(fetch, "/admin/users", policy: @policy).fix =~ "search: true, index: false"
    end

    test "a page that says noindex where the policy lets search engines list it fails" do
      for {headers, head} <- [{[], @noindex_meta}, {[{"x-robots-tag", "noindex"}], ""}] do
        result = indexing(site(headers, head), "/about", policy: @policy)
        assert result.status == :fail
        assert result.detail =~ "but the policy lets search engines list it"
      end

      # Without a policy, nothing says it should be listed.
      assert indexing(site([], @noindex_meta), "/about").status == :pass
    end

    test "index: false without a noindex on the page fails, and so does a missing robots_tag" do
      result = indexing(site([], ""), "/drafts/one", policy: @policy)
      assert result.status == :fail
      assert result.detail =~ "the policy says index: false, but /drafts/one sends no noindex"
      assert result.detail =~ "googlebot: max-snippet:0"

      # A <meta> tag says it as well as the header.
      head = @noindex_meta <> ~s(<meta name="googlebot" content="max-snippet:0">)
      assert indexing(site([], head), "/drafts/one", policy: @policy).status == :pass
    end

    test "a noindex for one crawler the policy does not name is a warning" do
      result =
        indexing(site([{"x-robots-tag", "bingbot: noindex"}], ""), "/about", policy: @policy)

      assert result.status == :warn
      assert result.detail =~ "says noindex to bingbot"
    end
  end

  test "only and skip choose the rules" do
    assert [%{rule: :link_tag}] = Signpost.Test.check(TestSite, "/", only: [:link_tag])
    refute Enum.any?(Signpost.Test.check(TestSite, "/", skip: [:robots]), &(&1.rule == :robots))
  end

  test "robots.txt that answers 503 is a block" do
    fetch = fn
      :get, "http://x.test/robots.txt", _ -> {:ok, %{status: 503, headers: [], body: ""}}
      _method, _url, _headers -> {:ok, %{status: 200, headers: [], body: "<html></html>"}}
    end

    assert [%{status: :fail, detail: detail}] =
             Check.run("http://x.test/", fetch: fetch, only: [:robots])

    assert detail =~ "503"
  end
end
