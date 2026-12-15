defmodule Signpost.RobotsTagTest do
  use ExUnit.Case, async: true

  alias Signpost.RobotsTag

  doctest RobotsTag

  describe "parse_entry/1" do
    test "reads a crawler's name, but not a directive that takes a value" do
      assert RobotsTag.parse_entry("max-image-preview:large") ==
               {:ok, {nil, ["max-image-preview:large"]}}

      assert RobotsTag.parse_entry("unavailable_after: 2027-01-01") ==
               {:ok, {nil, ["unavailable_after:2027-01-01"]}}

      assert RobotsTag.parse_entry("bingbot: noarchive, nocache") ==
               {:ok, {"bingbot", ["noarchive", "nocache"]}}
    end

    test "none is noindex and nofollow" do
      assert RobotsTag.parse_entry("none") == {:ok, {nil, ["noindex", "nofollow"]}}
    end

    test "refuses what is not a header value" do
      assert {:error, _} = RobotsTag.parse_entry("")
      assert {:error, _} = RobotsTag.parse_entry("noindex\r\nSet-Cookie: x")
      assert {:error, _} = RobotsTag.parse_entry("googlebot:")
      assert {:error, _} = RobotsTag.parse_entry("google bot: noindex")
      assert {:error, _} = RobotsTag.parse_entry(:noindex)
      assert {:error, message} = RobotsTag.parse_entry("nosnippet, googlebot: noindex")
      assert message =~ "a value of its own"
    end
  end

  describe "parse/1" do
    test "reads separate lines, and one line that a server joined" do
      separate = RobotsTag.parse(["noindex, noimageindex", "googlebot: max-snippet:0"])
      joined = RobotsTag.parse(["noindex, noimageindex, googlebot: max-snippet:0"])

      assert separate == joined
      assert RobotsTag.noindex?(joined)
      assert "max-snippet:0" in RobotsTag.for_agent(joined, "googlebot")
      assert "noindex" in RobotsTag.for_agent(joined, "googlebot")
      refute "max-snippet:0" in RobotsTag.for_agent(joined, nil)
    end

    test "a noindex for one crawler is not one for every crawler" do
      directives = RobotsTag.parse(["googlebot: noindex"])
      refute RobotsTag.noindex?(directives)
      assert RobotsTag.noindex?(directives, "googlebot")
    end
  end

  test "from_meta/2 reads robots and the named crawlers' tags" do
    {:ok, document} =
      Floki.parse_document("""
      <head>
        <meta name="ROBOTS" content="noindex, follow">
        <meta name="googlebot" content="nosnippet">
        <meta name="description" content="noindex is a word here">
      </head>
      """)

    directives = RobotsTag.from_meta(document)
    assert directives[nil] == MapSet.new(["noindex", "follow"])
    assert directives["googlebot"] == MapSet.new(["nosnippet"])
    assert map_size(directives) == 2
  end

  test "lines/2 puts every crawler's directives first, then each crawler's" do
    assert RobotsTag.lines(false, ["bingbot: noarchive", "nosnippet", "bingbot: nocache"]) ==
             ["noindex, nosnippet", "bingbot: noarchive, nocache"]
  end

  test "unknown/1 names what Google and Bing do not document" do
    assert RobotsTag.unknown(["noai", "googlebot: nosnippet, noimageai"]) == ["noai", "noimageai"]
    assert RobotsTag.unknown(["max-snippet:20", "nosnippet"]) == []
  end
end
