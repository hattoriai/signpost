defmodule Signpost.MixTasksTest do
  use ExUnit.Case, async: false

  alias Mix.Tasks.Signpost.Check
  alias Mix.Tasks.Signpost.Prompt

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  describe "mix signpost.check --static" do
    test "passes a policy with no errors" do
      Check.run(["--policy", "Signpost.TestPolicy", "--static"])
      assert_received {:mix_shell, :info, ["\nThe policy" <> _]}
      assert_received {:mix_shell, :info, ["  pass  no problems"]}
    end

    test "needs a policy" do
      assert_raise Mix.Error, ~r/--static checks a policy/, fn ->
        Check.run(["--static"])
      end
    end

    test "says when a module is not a policy" do
      assert_raise Mix.Error, ~r/does not use Signpost.Policy/, fn ->
        Check.run(["--policy", "Signpost.TestSite", "--static"])
      end
    end
  end

  describe "mix signpost.prompt" do
    test "prints the prompt, with the policy" do
      Prompt.run(["policy", "--policy", "Signpost.TestPolicy"])
      assert_received {:mix_shell, :info, [text]}
      assert text =~ "# Decide what AI agents may do on signpost"
      assert text =~ "| `/stories/*` |"
      assert text =~ "defmodule Signpost.TestPolicy do"
    end

    test "names the prompts when one is unknown" do
      assert_raise Mix.Error, ~r/Prompts: setup, policy, llms_txt, fix/, fn ->
        Prompt.run(["other"])
      end
    end
  end
end
