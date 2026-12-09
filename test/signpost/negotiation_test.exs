defmodule Signpost.NegotiationTest do
  use ExUnit.Case, async: true

  alias Signpost.Negotiation

  doctest Negotiation

  for {accept, expected} <- [
        {"text/markdown", :markdown},
        {"text/html, text/markdown;q=0.5", :html},
        {"text/html;q=0.5, text/markdown", :markdown},
        {"text/markdown, text/html", :markdown},
        {"text/html, text/markdown", :markdown},
        {"*/*", :html},
        {"", :html},
        {nil, :html},
        {"text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", :html},
        {"text/*", :html},
        {"text/*, text/markdown", :markdown},
        {"text/markdown;q=0.9, */*", :html},
        {"text/markdown, */*;q=0.1", :markdown},
        {"text/markdown, text/html, */*", :markdown},
        {"image/png", nil},
        {"application/json", nil},
        {"text/html;q=0, text/markdown;q=0", nil},
        {"text/html;q=0, */*", :markdown},
        {"TEXT/MARKDOWN", :markdown},
        {"text/markdown; charset=utf-8; q=0.8, text/html; q=0.7", :markdown},
        {"text/markdown;q=nonsense, text/html", :html},
        {"garbage", :html}
      ] do
    test "Accept: #{inspect(accept)} → #{inspect(expected)}" do
      assert Negotiation.negotiate(unquote(accept)) == unquote(expected)
    end
  end
end
