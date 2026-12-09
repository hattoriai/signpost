defmodule Signpost.PolicyTest do
  use ExUnit.Case, async: true

  alias Signpost.Bots
  alias Signpost.Policy
  alias Signpost.Robots.Parser
  alias Signpost.TestPolicy

  doctest Policy

  describe "settings/2" do
    test "the longest pattern wins and changes only what it names" do
      policy =
        Policy.new(
          defaults: [search: true, ai_input: true, ai_train: false],
          paths: [{"/docs/*", markdown: true, ai_train: true}, {"/docs/private/*", search: false}]
        )

      assert Policy.settings(policy, "/") == %{
               search: true,
               ai_input: true,
               ai_train: false,
               markdown: false
             }

      assert Policy.settings(policy, "/docs/a") == %{
               search: true,
               ai_input: true,
               ai_train: true,
               markdown: true
             }

      assert Policy.settings(policy, "/docs/private/a") ==
               %{search: false, ai_input: true, ai_train: true, markdown: true}
    end

    test "an exact path wins over a * of the same length" do
      policy = TestPolicy.__signpost__()
      refute Policy.markdown?(policy, "/docs/private")
      assert Policy.markdown?(policy, "/docs/start")
    end
  end

  describe "robots/1" do
    test "says, for each class of bot, what the policy says" do
      parsed = TestPolicy |> Policy.fetch() |> Policy.robots() |> Parser.parse()

      for {agent, path, allowed?} <- [
            {"Googlebot", "/", true},
            {"Googlebot", "/admin/users", false},
            {"Claude-SearchBot", "/", true},
            {"Claude-SearchBot", "/stories/one", false},
            {"ChatGPT-User", "/stories/one", false},
            {"GPTBot", "/", false},
            {"GPTBot", "/docs/start", true},
            {"GPTBot", "/docs/start.md", true},
            {Bots.training_token(), "/about", false},
            {"ClaudeBot", "/admin/x", false}
          ] do
        assert Parser.allowed?(parsed, agent, path) == allowed?, "#{agent} on #{path}"
      end
    end

    test "puts each Content-Signal inside its group, and leaves out groups it does not need" do
      text = TestPolicy |> Policy.fetch() |> Policy.robots()

      assert text =~
               "User-agent: *\nContent-Signal: search=yes, ai-input=yes, ai-train=no\nAllow: /\n"

      assert text |> Parser.parse() |> Parser.content_signal_problems() == []
      assert text =~ "Sitemap: http://www.example.com/sitemap.xml\n"

      open = Policy.new(defaults: [search: true, ai_input: true, ai_train: true])

      assert Policy.robots(open) ==
               "User-agent: *\nContent-Signal: search=yes, ai-input=yes, ai-train=yes\nAllow: /\n"
    end
  end

  describe "lint/1" do
    test "the test policy has no errors" do
      refute Enum.any?(Policy.lint(TestPolicy.__signpost__()), &match?({:error, _}, &1))
    end

    test "finds duplicates, stray examples and patterns no check can reach" do
      policy =
        Policy.new(
          defaults: [search: true, ai_input: true, ai_train: false],
          paths: [
            {"/docs/*", markdown: true, examples: ["/blog/x"]},
            {"/docs/*", ai_train: true},
            {"/guides/*", markdown: true}
          ]
        )

      problems = Policy.lint(policy)
      assert {:error, "/docs/* has more than one rule"} in problems
      assert {:error, "the example /blog/x is not under /docs/*"} in problems

      assert {:warning,
              "/guides/* has no examples: the checks find its pages only in the sitemap"} in problems
    end
  end

  describe "the policy must be decided" do
    test "defaults that leave a signal out do not compile" do
      assert_raise CompileError, ~r/the defaults must decide ai_train/, fn ->
        Code.compile_string("""
        defmodule Signpost.PolicyTest.Undecided do
          use Signpost.Policy
          defaults search: true, ai_input: true
        end
        """)
      end
    end

    test "unknown settings and values that are not booleans do not compile" do
      assert_raise ArgumentError, ~r/unknown settings/, fn ->
        Policy.new(defaults: [search: true, ai_input: true, ai_train: false, train: true])
      end

      assert_raise ArgumentError, ~r/true or false/, fn ->
        Policy.new(defaults: [search: true, ai_input: "yes", ai_train: false])
      end
    end
  end
end
