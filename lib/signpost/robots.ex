defmodule Signpost.Robots do
  @moduledoc """
  A `robots.txt` written from a policy, so the policy is stated once and
  the syntax is right.

      Signpost.Robots.render(
        disallow: ["/admin/", "/settings"],
        content_signal: [search: true, ai_input: true, ai_train: false],
        ai_search: :allow,
        ai_training: :deny,
        sitemap: "https://example.com/sitemap.xml"
      )

  Signpost never chooses the policy for you. Without `:content_signal`
  there is no `Content-Signal` line, and AI bots follow `User-agent: *`.
  `mix signpost.check` says what is still to decide, and
  `priv/prompts/robots_policy.md` has the questions to ask the site's
  owner.

  ## Options

    * `:allow` and `:disallow` - the rules for `User-agent: *`. Default:
      `allow: ["/"]`.
    * `:content_signal` - the Content Signals for `User-agent: *`:
      `[search: boolean, ai_input: boolean, ai_train: boolean]`. `search`
      is search results, `ai_input` is live context for AI answers, and
      `ai_train` is model training. Leave out a key to say nothing about it.
    * `:ai_search` - what the AI search bots and the user fetchers
      (`Signpost.Bots.search/0` and `user/0`) may read:
      * `:allow` (the default) - no group of their own. They follow
        `User-agent: *`.
      * `:deny` - nothing.
      * `[only: patterns]` - only these pages (`Signpost.Paths`
        patterns), their Markdown, and `/llms.txt`. Add `content_signal:`
        to give this group its own signals.
    * `:ai_training` - what the training crawlers (`Signpost.Bots.training/0`)
      and the training token (`Signpost.Bots.training_token/0`) may read:
      * `:allow` (the default) - no group of their own.
      * `:deny` - nothing.
      * `[disallow: paths]` - all but these paths.
    * `:groups` - more groups, as `{agents, rules}`, for example
      `{["Bingbot"], ["Crawl-delay: 1", "Allow: /"]}`.
    * `:sitemap` - one sitemap URL or a list.

  Each `Content-Signal` line is inside a group that has rules, after the
  group's `User-agent` lines. A parser that skips the line must not merge
  two groups.

  `ai_training: :deny` with `content_signal: [ai_train: true]` raises:
  the two say opposite things.
  """

  alias Signpost.Bots

  @type signals :: [search: boolean(), ai_input: boolean(), ai_train: boolean()]

  @doc "The `robots.txt` text for a policy. See the module documentation."
  @spec render(keyword()) :: String.t()
  def render(opts \\ []) do
    opts =
      Keyword.validate!(opts,
        allow: ["/"],
        disallow: [],
        content_signal: nil,
        ai_search: :allow,
        ai_training: :allow,
        groups: [],
        sitemap: nil
      )

    check_consistent!(opts)

    groups =
      [everyone(opts), search_group(opts[:ai_search]), training_group(opts[:ai_training])] ++
        Enum.map(opts[:groups], fn {agents, rules} -> group(agents, rules) end)

    sitemaps = opts[:sitemap] |> List.wrap() |> Enum.map(&"Sitemap: #{&1}")

    groups
    |> Enum.reject(&is_nil/1)
    |> Kernel.++(if sitemaps == [], do: [], else: [Enum.join(sitemaps, "\n")])
    |> Enum.join("\n\n")
    |> Kernel.<>("\n")
  end

  @doc """
  A `Content-Signal` line.

      iex> Signpost.Robots.content_signal(search: true, ai_input: false, ai_train: false)
      "Content-Signal: search=yes, ai-input=no, ai-train=no"
  """
  @spec content_signal(signals()) :: String.t()
  def content_signal(signals) do
    values =
      for key <- [:search, :ai_input, :ai_train], Keyword.has_key?(signals, key) do
        name = key |> Atom.to_string() |> String.replace("_", "-")
        "#{name}=#{if signals[key], do: "yes", else: "no"}"
      end

    "Content-Signal: " <> Enum.join(values, ", ")
  end

  defp check_consistent!(opts) do
    if opts[:ai_training] == :deny and get_in(opts, [:content_signal, :ai_train]) == true do
      raise ArgumentError,
            "ai_training: :deny and content_signal: [ai_train: true] say opposite things"
    end
  end

  defp everyone(opts) do
    signal = if opts[:content_signal], do: [content_signal(opts[:content_signal])], else: []

    rules =
      Enum.map(opts[:allow], &"Allow: #{&1}") ++ Enum.map(opts[:disallow], &"Disallow: #{&1}")

    group(["*"], signal ++ rules)
  end

  defp search_group(:allow), do: nil
  defp search_group(:deny), do: group(Bots.search() ++ Bots.user(), ["Disallow: /"])

  defp search_group(only) when is_list(only) do
    only = Keyword.validate!(only, only: [], content_signal: nil)
    signal = if only[:content_signal], do: [content_signal(only[:content_signal])], else: []
    allowed = Enum.flat_map(only[:only], &allow_lines/1)

    group(Bots.search() ++ Bots.user(), signal ++ allowed ++ ["Allow: /llms.txt", "Disallow: /"])
  end

  defp training_group(:allow), do: nil

  defp training_group(:deny),
    do: group([Bots.training_token() | Bots.training()], ["Disallow: /"])

  defp training_group(disallow: paths),
    do: group([Bots.training_token() | Bots.training()], Enum.map(paths, &"Disallow: #{&1}"))

  # A page and its Markdown. "/about" covers "/about.md" as a prefix; "/" and
  # "/docs/" end with $ so they do not cover everything below them.
  defp allow_lines(pattern) do
    cond do
      String.ends_with?(pattern, "*") ->
        ["Allow: " <> String.trim_trailing(pattern, "*")]

      String.ends_with?(pattern, "/") ->
        ["Allow: #{pattern}$", "Allow: #{pattern}?", "Allow: #{pattern}index.md"]

      true ->
        ["Allow: #{pattern}"]
    end
  end

  defp group(agents, rules),
    do: Enum.map_join(agents, "\n", &"User-agent: #{&1}") <> "\n" <> Enum.join(rules, "\n")
end
