defmodule Signpost.Negotiation do
  @moduledoc """
  Chooses between a page's HTML and its Markdown from an `Accept` header.

  It compares q-values and does not match substrings. The most specific
  range that matches a type gives its q-value: the type itself, then
  `text/*`, then `*/*`. When the q-values are the same, Markdown wins only
  if the client names `text/markdown` itself, so a browser's `*/*` still
  gets HTML. A request without an `Accept` header is `*/*`.

      iex> Signpost.Negotiation.negotiate("text/markdown")
      :markdown
      iex> Signpost.Negotiation.negotiate("text/html, text/markdown;q=0.5")
      :html
      iex> Signpost.Negotiation.negotiate("text/html,application/xhtml+xml,*/*;q=0.8")
      :html
      iex> Signpost.Negotiation.negotiate("image/png")
      nil
  """

  @doc "`:html`, `:markdown`, or `nil` when the client accepts neither."
  @spec negotiate(String.t() | nil) :: :html | :markdown | nil
  def negotiate(accept) do
    ranges = parse(accept)
    {html_q, _} = quality(ranges, "text", "html")
    {markdown_q, named?} = quality(ranges, "text", "markdown")

    cond do
      html_q == 0 and markdown_q == 0 -> nil
      markdown_q > html_q -> :markdown
      markdown_q == html_q and named? -> :markdown
      true -> :html
    end
  end

  @doc "The media ranges of an `Accept` header, as `{type, subtype, q}`."
  @spec parse(String.t() | nil) :: [{String.t(), String.t(), float()}]
  def parse(accept) when accept in [nil, ""], do: [{"*", "*", 1.0}]

  def parse(accept) do
    accept
    |> String.split(",")
    |> Enum.flat_map(&range/1)
    |> case do
      [] -> [{"*", "*", 1.0}]
      ranges -> ranges
    end
  end

  defp range(part) do
    [media | params] = part |> String.split(";") |> Enum.map(&String.trim/1)

    case media |> String.downcase() |> String.split("/") do
      [type, subtype] when type != "" and subtype != "" -> [{type, subtype, q(params)}]
      _other -> []
    end
  end

  defp q(params) do
    Enum.find_value(params, 1.0, fn param ->
      with [key, value] <- String.split(param, "=", parts: 2),
           "q" <- key |> String.trim() |> String.downcase() do
        parse_q(value)
      else
        _other -> nil
      end
    end)
  end

  defp parse_q(value) do
    case Float.parse(String.trim(value)) do
      {q, _} -> q |> max(0.0) |> min(1.0)
      :error -> 0.0
    end
  end

  # {q, named exactly?} from the most specific matching range. Among ranges
  # of the same specificity, the highest q wins.
  defp quality(ranges, type, subtype) do
    ranges
    |> Enum.flat_map(fn
      {^type, ^subtype, q} -> [{2, q}]
      {^type, "*", q} -> [{1, q}]
      {"*", "*", q} -> [{0, q}]
      _other -> []
    end)
    |> Enum.max(fn -> {-1, 0.0} end)
    |> then(fn {specificity, q} -> {q, specificity == 2} end)
  end
end
