defmodule Signpost.PolicyTest do
  use ExUnit.Case, async: true

  alias Signpost.TestHosts.UserSite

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

    test "a class that differs from * only in the defaults still gets its group" do
      # As indie.camera: AI search bots read the pages about the site, and
      # nothing else; everyone else reads everything.
      policy =
        Policy.new(
          defaults: [search: true, ai_input: false, ai_train: false],
          paths: [
            {"/", ai_input: true, markdown: true},
            {"/about", ai_input: true, markdown: true}
          ],
          disallow: ["/settings"]
        )

      robots = Policy.robots(policy)
      parsed = Parser.parse(robots)

      assert Parser.allowed?(parsed, "Googlebot", "/stories/1")
      refute Parser.allowed?(parsed, "OAI-SearchBot", "/stories/1")
      assert Parser.allowed?(parsed, "OAI-SearchBot", "/about")
      assert robots =~ "Content-Signal: search=yes, ai-input=yes, ai-train=no"
      assert Policy.lint(policy) == []
    end

    test "leaves out the lines the shorter rules already say" do
      policy =
        Policy.new(
          defaults: [search: true, ai_input: false, ai_train: false],
          paths: [{"/about", ai_input: true, markdown: true}],
          disallow: ["/settings"]
        )

      everyone = policy |> Policy.robots() |> String.split("\n\n") |> hd()

      assert everyone ==
               "User-agent: *\nContent-Signal: search=yes, ai-input=no, ai-train=no\nAllow: /\n" <>
                 "Disallow: /settings$\nDisallow: /settings?\nDisallow: /settings.md$"
    end

    test "a group that may read some paths says yes to its own use there" do
      user = UserSite |> Policy.fetch() |> Policy.robots()

      assert [
               "search=yes, ai-input=no, ai-train=no",
               "search=yes, ai-input=yes, ai-train=no",
               _training
             ] =
               Regex.scan(~r/Content-Signal: (.*)/, user, capture: :all_but_first)
               |> List.flatten()

      docs = TestPolicy |> Policy.fetch() |> Policy.robots()
      assert docs =~ "Content-Signal: search=yes, ai-input=yes, ai-train=yes\nDisallow: /\n"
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

  describe "named segments" do
    test "are matched as a router matches them, and given to the function" do
      policy = TestPolicy.__signpost__()

      assert Policy.markdown_source(policy, "/app/one") ==
               {Signpost.TestSite.AppMarkdown, :render}

      assert Policy.params(policy, "/app/one") == %{"id" => "one"}
      assert Policy.markdown_source(policy, "/app/one/more") == false
      assert Policy.markdown_source(policy, "/about") == :html
    end

    test "a literal segment is more specific than a named one" do
      policy =
        Policy.new(
          defaults: [search: true, ai_input: true, ai_train: false],
          paths: [{"/:story", ai_train: true, examples: ["/s1"]}, {"/about", ai_train: false}]
        )

      assert Policy.settings(policy, "/s1").ai_train
      refute Policy.settings(policy, "/about").ai_train
    end

    test "robots.txt follows them, and lint says where it cannot" do
      user = UserSite.__signpost__()
      parsed = user |> Policy.robots() |> Parser.parse()
      assert Parser.allowed?(parsed, "OAI-SearchBot", "/s1")
      refute Parser.allowed?(parsed, "OAI-SearchBot", "/s1/comments")
      refute Enum.any?(Policy.lint(user), &match?({:error, _}, &1))
    end

    test "lint reports what robots.txt cannot say: /*$ matches / too" do
      policy =
        Policy.new(
          defaults: [search: true, ai_input: false, ai_train: false],
          paths: [{"/:story", ai_input: true, examples: ["/s1"]}]
        )

      assert {:error, "robots.txt does not say what the policy says for OAI-SearchBot on /"} in Policy.lint(
               policy
             )
    end
  end

  describe "Markdown from a function" do
    test "a missing function is an error, but not at compile time" do
      missing =
        Policy.new(
          defaults: [search: true, ai_input: true, ai_train: false],
          paths: [{"/app/*", markdown: {Signpost.Nowhere, :render}, examples: ["/app/1"]}]
        )

      assert {:error, "/app/*: Signpost.Nowhere.render/1 does not exist"} in Policy.lint(missing)
      refute Enum.any?(Policy.lint(missing, functions: false), &match?({:error, _}, &1))
    end

    test "takes a module and a function, nothing else" do
      assert_raise ArgumentError, ~r/markdown is true, false or \{Module, :function\}/, fn ->
        Policy.new(
          defaults: [search: true, ai_input: true, ai_train: false],
          paths: [{"/x", markdown: "yes"}]
        )
      end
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
