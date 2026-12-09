defmodule Signpost.RobotsTest do
  use ExUnit.Case, async: true

  alias Signpost.Robots.Parser

  doctest Signpost.Robots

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

    test "unknown lines do not split a run of User-agent lines" do
      parsed =
        Parser.parse("User-agent: A\nContent-Signal: ai-train=no\nUser-agent: B\nDisallow: /\n")

      refute Parser.allowed?(parsed, "A", "/")
      refute Parser.allowed?(parsed, "B", "/")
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
