defmodule Signpost.RobotsTest do
  use ExUnit.Case, async: true

  alias Signpost.Bots
  alias Signpost.Robots
  alias Signpost.Robots.Parser

  doctest Robots

  test "with no policy, everything is allowed and nothing is signalled" do
    assert Robots.render() == "User-agent: *\nAllow: /\n"
  end

  test "the signal sits inside the * group, after its User-agent line" do
    text =
      Robots.render(
        disallow: ["/admin/"],
        content_signal: [search: true, ai_input: true, ai_train: true],
        sitemap: "https://example.com/sitemap.xml"
      )

    assert text ==
             """
             User-agent: *
             Content-Signal: search=yes, ai-input=yes, ai-train=yes
             Allow: /
             Disallow: /admin/

             Sitemap: https://example.com/sitemap.xml
             """

    assert text |> Parser.parse() |> Parser.content_signal_problems() == []
  end

  test "ai_training: :deny turns away the training crawlers and the training token" do
    parsed = [ai_training: :deny] |> Robots.render() |> Parser.parse()

    for agent <- [Bots.training_token() | Bots.training()],
        do: refute(Parser.allowed?(parsed, agent, "/"))

    for agent <- Bots.search() ++ Bots.user(), do: assert(Parser.allowed?(parsed, agent, "/"))
  end

  test "ai_search: [only: pages] lets search bots read those pages, their Markdown and llms.txt" do
    parsed =
      [
        content_signal: [search: true, ai_input: false, ai_train: false],
        ai_search: [
          only: ["/", "/about", "/docs/*"],
          content_signal: [search: true, ai_input: true, ai_train: false]
        ],
        ai_training: :deny
      ]
      |> Robots.render()
      |> Parser.parse()

    for path <- ~w(/ /?lang=pt /index.md /about /about.md /docs/start /llms.txt),
        do: assert(Parser.allowed?(parsed, "Claude-SearchBot", path), path)

    for path <- ~w(/stories /stories/a /admin),
        do: refute(Parser.allowed?(parsed, "OAI-SearchBot", path), path)

    # Everyone else follows *.
    assert Parser.allowed?(parsed, "Googlebot", "/stories")
    assert parsed |> Parser.content_signal_problems() == []
  end

  test "ai_training: [disallow: paths] keeps training to the rest" do
    parsed = [ai_training: [disallow: ["/blog/"]]] |> Robots.render() |> Parser.parse()

    assert Parser.allowed?(parsed, "GPTBot", "/docs")
    refute Parser.allowed?(parsed, "GPTBot", "/blog/post")
  end

  test "a policy that contradicts itself raises" do
    assert_raise ArgumentError, fn ->
      Robots.render(ai_training: :deny, content_signal: [ai_train: true])
    end
  end

  describe "Parser" do
    test "a bot follows the groups that name it, else *" do
      parsed =
        Parser.parse("""
        User-agent: *
        Disallow: /private

        User-agent: GPTBot
        Disallow: /
        """)

      refute Parser.allowed?(parsed, "gptbot", "/")
      assert Parser.allowed?(parsed, "ClaudeBot", "/")
      refute Parser.allowed?(parsed, "ClaudeBot", "/private/x")
    end

    test "the longest rule wins, Allow wins a tie, * and $ match" do
      parsed =
        Parser.parse("""
        User-agent: *
        Disallow: /
        Allow: /$
        Allow: /docs/*.md$
        Disallow: /docs/
        Allow: /docs/
        """)

      assert Parser.allowed?(parsed, "Bot", "/")
      refute Parser.allowed?(parsed, "Bot", "/other")
      assert Parser.allowed?(parsed, "Bot", "/docs/a/b.md")
      assert Parser.allowed?(parsed, "Bot", "/docs/x")
    end

    test "a Content-Signal line between two User-agent lines, or outside any group" do
      between =
        Parser.parse("User-agent: A\nContent-Signal: ai-train=no\nUser-agent: B\nDisallow: /\n")

      assert [{:between_user_agents, "ai-train=no"}] = Parser.content_signal_problems(between)

      outside = Parser.parse("Content-Signal: ai-train=no\nUser-agent: *\nAllow: /\n")
      assert [{:outside_group, _}] = Parser.content_signal_problems(outside)

      assert Parser.content_signal_problems(Parser.parse("User-agent: *\nAllow: /\n")) == [
               :missing
             ]
    end
  end
end
