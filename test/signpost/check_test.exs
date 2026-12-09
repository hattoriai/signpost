defmodule Signpost.CheckTest do
  use ExUnit.Case, async: true

  alias Signpost.Check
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

  test "a site behind Signpost passes every rule but the robots policy it chose" do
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
