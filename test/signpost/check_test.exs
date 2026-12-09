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
             ~w(/ /about /app/one /docs/guide /docs/private /docs/start /stories/one)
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

    for rule <- Check.rules() -- [:robots, :read_budget],
        do: assert(results[rule].status == :fail, "#{rule} should fail")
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
