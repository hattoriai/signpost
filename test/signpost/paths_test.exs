defmodule Signpost.PathsTest do
  use ExUnit.Case, async: true

  alias Signpost.Paths

  doctest Paths

  test "patterns: exact paths and everything below a *" do
    patterns = ["/", "/about", "/docs/*"]

    assert Paths.page?("/", patterns)
    assert Paths.page?("/about", patterns)
    assert Paths.page?("/docs/a/b", patterns)
    refute Paths.page?("/docs/", patterns)
    refute Paths.page?("/about/team", patterns)
    refute Paths.page?("/docs/secret", patterns, ["/docs/secret"])
  end

  test ":all: every path that looks like a page" do
    assert Paths.page?("/", :all)
    assert Paths.page?("/blog/post", :all)
    assert Paths.page?("/blog/", :all)
    refute Paths.page?("/app.js", :all)
    refute Paths.page?("/robots.txt", :all)
    refute Paths.page?("/blog/post", :all, ["/blog/*"])
  end
end
