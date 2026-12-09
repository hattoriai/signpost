defmodule Signpost.Paths do
  @moduledoc """
  Which paths are pages, and the address of each page's Markdown.

  A pattern is a path (`"/"`, `"/about"`, `"/docs/"`) or a path that ends
  in `*` (`"/blog/*"`), which matches everything below it at any depth.
  `:all` matches every path that looks like a page: one that ends in `/`
  or whose last segment has no extension.
  """

  @type pattern :: String.t()
  @type patterns :: :all | [pattern()]

  @doc """
  The Markdown address of a page.

      iex> Signpost.Paths.markdown_path("/")
      "/index.md"
      iex> Signpost.Paths.markdown_path("/docs/")
      "/docs/index.md"
      iex> Signpost.Paths.markdown_path("/about")
      "/about.md"
  """
  @spec markdown_path(String.t()) :: String.t()
  def markdown_path(path) do
    if String.ends_with?(path, "/"), do: path <> "index.md", else: path <> ".md"
  end

  @doc """
  The page of a Markdown address, the reverse of `markdown_path/1`, or nil.

      iex> Signpost.Paths.page_path("/index.md")
      "/"
      iex> Signpost.Paths.page_path("/docs/index.md")
      "/docs/"
      iex> Signpost.Paths.page_path("/about.md")
      "/about"
      iex> Signpost.Paths.page_path("/about")
      nil
  """
  @spec page_path(String.t()) :: String.t() | nil
  def page_path(path) do
    cond do
      not String.ends_with?(path, ".md") -> nil
      String.ends_with?(path, "/index.md") -> String.trim_trailing(path, "index.md")
      true -> String.trim_trailing(path, ".md")
    end
  end

  @doc "Whether `path` is a page under `patterns`, and not under `except`."
  @spec page?(String.t(), patterns(), [pattern()]) :: boolean()
  def page?(path, patterns, except \\ []) do
    matches?(path, patterns) and not matches?(path, except)
  end

  @doc """
  Whether `path` matches any of `patterns`.

  A pattern is written as a Phoenix route: literal segments, named
  segments (`:id`) that match one segment, and a last `*` that matches
  one or more segments.

      iex> Signpost.Paths.matches?("/stories/42", ["/stories/:id"])
      true
      iex> Signpost.Paths.matches?("/stories/42/edit", ["/stories/:id"])
      false
      iex> Signpost.Paths.matches?("/docs/a/b", ["/docs/*"])
      true
      iex> Signpost.Paths.matches?("/docs/", ["/docs/*"])
      false

  A named segment does not match a segment with a dot in it, such as
  `favicon.ico`: a page's address has none.
  """
  @spec matches?(String.t(), patterns()) :: boolean()
  def matches?(path, :all), do: page_like?(path)

  def matches?(path, patterns) when is_list(patterns),
    do: Enum.any?(patterns, &match?({:ok, _}, params(&1, path)))

  @doc """
  The values of a pattern's named segments in `path`, or `:error` when
  the pattern does not match.

      iex> Signpost.Paths.params("/:handle/stories/:id", "/ana/stories/42")
      {:ok, %{"handle" => "ana", "id" => "42"}}
      iex> Signpost.Paths.params("/about", "/pricing")
      :error
  """
  @spec params(pattern(), String.t()) :: {:ok, %{String.t() => String.t()}} | :error
  def params(pattern, path),
    do: segments(String.split(pattern, "/"), String.split(path, "/"), %{})

  defp segments(["*"], rest, acc) when rest not in [[], [""]], do: {:ok, acc}

  defp segments([":" <> name | pattern], [segment | path], acc)
       when segment != "" and name != "" do
    if String.contains?(segment, "."),
      do: :error,
      else: segments(pattern, path, Map.put(acc, name, segment))
  end

  defp segments([same | pattern], [same | path], acc), do: segments(pattern, path, acc)
  defp segments([], [], acc), do: {:ok, acc}
  defp segments(_pattern, _path, _acc), do: :error

  defp page_like?(path) do
    String.ends_with?(path, "/") or
      path |> String.split("/") |> List.last() |> String.contains?(".") |> Kernel.not()
  end
end
