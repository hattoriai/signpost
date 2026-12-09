defmodule Signpost.PromptsTest do
  use ExUnit.Case, async: true

  alias Signpost.Prompts

  test "every prompt renders, and names only placeholders the tasks fill in" do
    known = ~w(app app_web policy policy_module results)

    for name <- Prompts.names() do
      text = Prompts.render(name, Map.new(known, &{&1, "<#{&1}>"}))
      refute text =~ "{{", "#{name} has a placeholder no task fills in"
      refute text =~ "(not given)"
    end
  end

  test "the policy as a table" do
    table = Prompts.describe_policy(Signpost.TestPolicy.__signpost__())
    assert table =~ "| `defaults` | yes | yes | no | no |"
    assert table =~ "| `/docs/*` | - | - | yes | yes |"
    assert table =~ "| `/admin/*` | no | no | no | no |"
  end

  test "the results as a list, failures only" do
    results = [
      {"https://x.test/",
       [
         %Signpost.Check.Result{rule: :robots, status: :pass, detail: "ok"},
         %Signpost.Check.Result{rule: :link_tag, status: :fail, detail: "no link", fix: "add it"}
       ]}
    ]

    assert Prompts.describe_results(results) ==
             "- https://x.test/\n  - `link_tag` (fail): no link\n    Suggested fix: add it"
  end
end
