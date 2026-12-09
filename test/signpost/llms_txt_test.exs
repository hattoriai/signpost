defmodule Signpost.LlmsTxtTest do
  use ExUnit.Case, async: true

  alias Signpost.LlmsTxt

  doctest LlmsTxt

  test "a rendered file is well formed" do
    text =
      LlmsTxt.render("Acme", "Anvils.", [{"Docs", [{"Install", "https://a.test/i.md", nil}]}])

    assert LlmsTxt.problems(text) == []
  end

  test "errors: no H1, no section, no links" do
    assert {:error, "the file does not start with an H1 (`# Name`)"} in LlmsTxt.problems(
             "## Docs\n- [A](https://a.test)\n"
           )

    assert {:error, "there is no H2 section (`## Section`)"} in LlmsTxt.problems(
             "# Acme\n> Anvils.\n"
           )

    assert {:error, "no section lists a link as `- [Title](url)`"} in LlmsTxt.problems(
             "# Acme\n> A.\n## Docs\nText\n"
           )
  end

  test "warnings: no summary, an empty section" do
    problems = LlmsTxt.problems("# Acme\n\n## Docs\n- [A](https://a.test): a\n\n## Optional\n")

    assert {:warning, "there is no one-line `>` summary after the H1"} in problems
    assert {:warning, "the section `Optional` lists no links"} in problems
    refute Enum.any?(problems, &match?({:error, _}, &1))
  end
end
