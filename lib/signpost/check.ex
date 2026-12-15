defmodule Signpost.Check do
  @moduledoc """
  Checks one page as an AI agent finds it, by the rules of the agent
  visibility checks (agent-visibility-check.netlify.app, by Evil Martians):

    1. `:robots` - robots.txt does not block the page for the bots in
       `Signpost.Bots.checked/0`. A missing robots.txt passes; a 429 or a
       5xx counts as a block. Blocking a bot can be a policy you chose: the
       result says which bots, and the fix says how to decide.
    2. `:server_html` - at least 200 characters of text in `<main>` or
       `<article>` (else `<body>`), without JavaScript.
    3. `:semantics` - the content is in `<main>` or `<article>`, and the
       page has exactly one `<h1>`.
    4. `:read_budget` - the main content ends within the first 100,000
       characters of the page as a reader that keeps inline scripts and
       styles sees it.
    5. `:markdown_url` - the page's `.md` address answers 200 with
       `text/markdown; charset=utf-8`.
    6. `:negotiation` - `Accept: text/markdown` gets Markdown,
       `Accept: text/html, text/markdown;q=0.5` gets HTML,
       `Accept: image/png` gets 406 or HTML (never a 5xx), and both
       representations carry `Vary: Accept`.
    7. `:link_tag` - `<link rel="alternate" type="text/markdown">` inside
       `<head>`.
    8. `:link_header` - `Link: <…>; rel="alternate"; type="text/markdown"`
       on the HTML.
    9. `:content_signal` - a `Content-Signal` line inside a `User-agent`
       group that has rules, never between two `User-agent` lines.
    10. `:llms_txt` - `/llms.txt` starts with an H1 and has H2 sections
        that list links.
    11. `:indexing` - a page that says `noindex` (in `X-Robots-Tag` or
        `<meta name="robots">`) is one that crawlers may fetch. A
        `noindex` that robots.txt hides is never read, and the page's
        address may still be listed: a warning. This rule is Signpost's
        own; the agent visibility checker does not have it.

  `run/2` takes a fetch function, so the same rules run over HTTP
  (`Signpost.Check.HTTP`, `mix signpost.check`) and in your tests,
  through your endpoint (`Signpost.Test`).

  ## With a policy

  Given `policy:` (`Signpost.Policy`), the checks hold the page to the
  policy's rules for its path, not to one rule for every site. On a page
  whose Markdown comes from a function, the rules about its HTML
  (`server_html`, `semantics`, `read_budget`) warn instead of failing.

    * `:robots` passes when each checked bot may read the page exactly
      when the policy says it may. GPTBot blocked on a path with
      `ai_train: false` passes.
    * The rules about the page itself (2 to 8) are skipped on a page the
      policy does not serve as Markdown: it is not one you show agents.
    * `:indexing` fails where the page says `noindex` and the policy lets
      search engines list it, where the policy says `index: false` and the
      page sends no `noindex`, and where a `robots_tag` value of the
      policy is missing. A `noindex` for one crawler that the policy does
      not name is a warning.
  """

  alias Signpost.Check.Result
  alias Signpost.Robots.Parser
  alias Signpost.RobotsTag

  @type response :: %{
          status: non_neg_integer(),
          headers: [{String.t(), String.t()}],
          body: binary()
        }
  @type fetch :: (method :: :get | :head,
                  url :: String.t(),
                  headers :: [{String.t(), String.t()}] ->
                    {:ok, response()} | {:error, term()})

  # Rules about the HTML. On a page whose Markdown comes from a function,
  # agents read the function's Markdown: a failure here concerns search
  # engines, and is a warning.
  @html_rules [:server_html, :semantics, :read_budget]

  @rules [
    :robots,
    :server_html,
    :semantics,
    :read_budget,
    :markdown_url,
    :negotiation,
    :link_tag,
    :link_header,
    :content_signal,
    :llms_txt,
    :indexing
  ]

  @min_text 200
  @read_budget 100_000

  @doc "The rules, in order."
  @spec rules() :: [atom()]
  def rules, do: @rules

  @doc """
  Runs the rules on the page at `url` (absolute), and returns a result for
  each. `opts`: `:fetch` (required), `:only` and `:skip` (lists of rules).
  """
  @spec run(String.t(), keyword()) :: [Result.t()]
  def run(url, opts) do
    fetch = Keyword.fetch!(opts, :fetch)
    policy = opts |> Keyword.get(:policy) |> then(&(&1 && Signpost.Policy.fetch(&1)))
    rules = opts |> Keyword.get(:only, @rules) |> Kernel.--(Keyword.get(opts, :skip, []))
    uri = URI.parse(url)
    page = fetch.(:get, url, [{"accept", "text/html"}])
    robots = fetch.(:get, origin(uri) <> "/robots.txt", [])
    ctx = %{fetch: fetch, url: url, uri: uri, page: page, robots: robots, policy: policy}

    source = if policy, do: Signpost.Policy.markdown_source(policy, uri.path || "/"), else: :html

    for rule <- @rules, rule in rules, do: result(rule, source, ctx)
  end

  defp result(rule, source, ctx) do
    cond do
      markdown_rule?(rule) and source == false ->
        skip(rule, "the policy does not serve #{ctx.uri.path} as Markdown")

      rule in @html_rules and is_tuple(source) ->
        rule |> check(ctx) |> from_function(source)

      true ->
        check(rule, ctx)
    end
  end

  defp from_function(%Result{status: :fail} = result, {module, function}) do
    %{
      result
      | status: :warn,
        detail:
          result.detail <>
            " (agents get the Markdown of #{inspect(module)}.#{function}/1; search engines read this HTML)"
    }
  end

  defp from_function(result, _source), do: result

  # The rules about a page shown to agents. robots.txt, Content-Signal and
  # llms.txt are about the site, and hold on every page.
  defp markdown_rule?(rule), do: rule not in [:robots, :content_signal, :llms_txt, :indexing]

  @doc "Whether every result passed (warnings and skipped rules pass)."
  @spec passed?([Result.t()]) :: boolean()
  def passed?(results), do: Enum.all?(results, &(&1.status != :fail))

  # 1
  defp check(:robots, %{robots: robots, uri: uri, policy: policy}) do
    path = (uri.path || "/") <> if(uri.query, do: "?" <> uri.query, else: "")

    case robots do
      {:ok, %{status: 200, body: body}} ->
        parsed = Parser.parse(body)
        if policy, do: robots_by_policy(parsed, policy, path), else: robots_open(parsed, path)

      {:ok, %{status: status}} when status in [404, 410] ->
        missing_robots(policy, uri.path || "/")

      {:ok, %{status: status}} ->
        robots_status(status)

      {:error, reason} ->
        fail(:robots, "robots.txt could not be fetched: #{inspect(reason)}", "Serve robots.txt.")
    end
  end

  # 2
  defp check(:server_html, ctx) do
    with_html(ctx, :server_html, fn document ->
      text =
        document
        |> content()
        |> Floki.filter_out("script, style, template, noscript")
        |> Floki.text()
        |> squash()

      if String.length(text) >= @min_text,
        do: pass(:server_html, "#{String.length(text)} characters of text without JavaScript"),
        else:
          fail(
            :server_html,
            "only #{String.length(text)} characters of text without JavaScript",
            "Render the page's content on the server, in <main>."
          )
    end)
  end

  # 3
  defp check(:semantics, ctx) do
    with_html(ctx, :semantics, fn document ->
      landmark? = Floki.find(document, "main, article") != []
      h1s = length(Floki.find(document, "h1"))

      problems =
        [
          unless(landmark?, do: "no <main> or <article>"),
          if(h1s != 1, do: "#{h1s} <h1> elements, not one")
        ]
        |> Enum.reject(&is_nil/1)

      if problems == [],
        do: pass(:semantics, "the content is in <main> or <article>, under one <h1>"),
        else:
          fail(:semantics, Enum.join(problems, "; "), "Put the content in <main>, with one <h1>.")
    end)
  end

  # 4
  defp check(:read_budget, %{page: {:ok, %{status: 200, body: body}}}) do
    ends_at = read_position(body)

    if ends_at <= @read_budget,
      do: pass(:read_budget, "the main content ends at character #{ends_at}"),
      else:
        fail(
          :read_budget,
          "the main content ends at character #{ends_at}, past #{@read_budget}",
          "Move large inline scripts and styles to files, and keep <head> light."
        )
  end

  defp check(:read_budget, ctx), do: page_failed(:read_budget, ctx)

  # 5
  defp check(:markdown_url, ctx) do
    url = markdown_url(ctx.uri)

    case ctx.fetch.(:get, url, []) do
      {:ok, %{status: 200} = response} ->
        markdown_response(url, response)

      {:ok, %{status: status}} ->
        fail(:markdown_url, "#{url} answers #{status}", "Serve the page as Markdown at #{url}.")

      {:error, reason} ->
        fail(:markdown_url, "#{url} could not be fetched: #{inspect(reason)}", "Serve it.")
    end
  end

  # 6
  defp check(:negotiation, ctx) do
    markdown = ctx.fetch.(:get, ctx.url, [{"accept", "text/markdown"}])
    html = ctx.fetch.(:get, ctx.url, [{"accept", "text/html, text/markdown;q=0.5"}])
    png = ctx.fetch.(:get, ctx.url, [{"accept", "image/png"}])

    problems =
      [
        unless(ok_type?(markdown, &markdown_type?/1),
          do: "Accept: text/markdown does not get Markdown"
        ),
        unless(ok_type?(html, &String.starts_with?(&1, "text/html")),
          do: "Accept: text/html, text/markdown;q=0.5 does not get HTML"
        ),
        unless(acceptable_png?(png), do: "Accept: image/png gets neither 406 nor HTML"),
        unless(vary_accept?(markdown) and vary_accept?(html), do: "Vary: Accept is missing")
      ]
      |> Enum.reject(&is_nil/1)

    if problems == [],
      do:
        pass(:negotiation, "Markdown and HTML by q-value, 406 for neither, Vary: Accept on both"),
      else:
        fail(
          :negotiation,
          Enum.join(problems, "; "),
          "Negotiate on Accept by q-value, answer 406 (or HTML) when neither is acceptable, and send Vary: Accept."
        )
  end

  # 7
  defp check(:link_tag, ctx) do
    with_html(ctx, :link_tag, fn document ->
      found = Floki.find(document, ~s(head link[rel="alternate"][type="text/markdown"][href]))

      if found != [],
        do: pass(:link_tag, ~s(<head> links to the Markdown)),
        else:
          fail(
            :link_tag,
            ~s(no <link rel="alternate" type="text/markdown"> inside <head>),
            ~s(Add <link rel="alternate" type="text/markdown" href="#{markdown_url(ctx.uri)}"> to <head>.)
          )
    end)
  end

  # 8
  defp check(:link_header, %{page: {:ok, %{status: 200} = response}} = ctx) do
    found =
      response
      |> header_values("link")
      |> Enum.flat_map(&String.split(&1, ~r/,(?=\s*<)/))
      |> Enum.any?(&(&1 =~ ~r/rel="?alternate"?/ and &1 =~ ~r/type="?text\/markdown"?/))

    if found,
      do: pass(:link_header, "the HTML's Link header points to the Markdown"),
      else:
        fail(
          :link_header,
          ~s(no Link: <…>; rel="alternate"; type="text/markdown" on the HTML),
          ~s(Send Link: <#{markdown_url(ctx.uri)}>; rel="alternate"; type="text/markdown".)
        )
  end

  defp check(:link_header, ctx), do: page_failed(:link_header, ctx)

  # 9
  defp check(:content_signal, %{robots: {:ok, %{status: 200, body: body}}}) do
    case body |> Parser.parse() |> Parser.content_signal_problems() do
      [] ->
        pass(:content_signal, "robots.txt has Content-Signal inside its groups")

      [:missing] ->
        fail(
          :content_signal,
          "robots.txt has no Content-Signal line",
          "Decide search, ai-input and ai-train (priv/prompts/robots_policy.md), then add " <>
            "content_signal: to Signpost.Robots, or a Content-Signal line under User-agent: *."
        )

      problems ->
        fail(
          :content_signal,
          describe_signal_problems(problems),
          "Move each Content-Signal line into a group, after its User-agent lines."
        )
    end
  end

  defp check(:content_signal, _ctx),
    do:
      fail(
        :content_signal,
        "there is no robots.txt to hold a Content-Signal line",
        "Serve a robots.txt."
      )

  # 10
  defp check(:llms_txt, ctx) do
    url = origin(ctx.uri) <> "/llms.txt"

    case ctx.fetch.(:get, url, []) do
      {:ok, %{status: 200, body: body}} ->
        problems = Signpost.LlmsTxt.problems(body)
        errors = for {:error, message} <- problems, do: message
        warnings = for {:warning, message} <- problems, do: message

        cond do
          errors != [] ->
            fail(:llms_txt, Enum.join(errors, "; "), "Follow the llmstxt.org format.")

          warnings != [] ->
            warn(:llms_txt, Enum.join(warnings, "; "), "Follow the llmstxt.org format.")

          true ->
            pass(:llms_txt, "/llms.txt is well formed")
        end

      {:ok, %{status: status}} ->
        fail(
          :llms_txt,
          "/llms.txt answers #{status}",
          "Write one: mix signpost.gen.llms_txt drafts it, and mix signpost.prompt llms_txt --copy gives your coding agent the rest."
        )

      {:error, reason} ->
        fail(:llms_txt, "/llms.txt could not be fetched: #{inspect(reason)}", "Serve it.")
    end
  end

  # 11
  defp check(:indexing, %{page: {:ok, response}} = ctx) do
    path = ctx.uri.path || "/"
    policy = ctx.policy
    expected = expected_robots_tag(policy, path)
    found = found_robots_tag(response, expected)
    noindex? = RobotsTag.noindex?(found)

    problems =
      if policy,
        do: indexing_problems(Signpost.Policy.settings(policy, path), expected, found, path),
        else: []

    unreadable =
      if noindex? and not crawlable?(ctx.robots, path),
        do: [
          {"#{path} says noindex, but robots.txt keeps crawlers from fetching it, so they " <>
             "never read it, and may list its address from links", unreadable_fix(policy, path)}
        ],
        else: []

    warnings = unreadable ++ unnamed_noindex(policy, expected, found, path)

    cond do
      problems != [] ->
        fail(
          :indexing,
          Enum.map_join(problems, "; ", &elem(&1, 0)),
          problems |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.join(" ")
        )

      warnings != [] ->
        warn(
          :indexing,
          Enum.map_join(warnings, "; ", &elem(&1, 0)),
          warnings |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.join(" ")
        )

      noindex? ->
        pass(:indexing, "#{path} says noindex, and crawlers may fetch it to read that")

      true ->
        pass(:indexing, "#{path} may be listed: it says no noindex")
    end
  end

  defp check(:indexing, ctx), do: page_failed(:indexing, ctx)

  defp markdown_response(url, response) do
    type = header(response, "content-type") || ""

    canonical? =
      response |> header_values("link") |> Enum.any?(&String.contains?(&1, ~s(rel="canonical")))

    note = if canonical?, do: " with a canonical Link", else: ", without a canonical Link"

    if markdown_type?(type),
      do: pass(:markdown_url, "#{url} answers text/markdown; charset=utf-8#{note}"),
      else:
        fail(:markdown_url, "#{url} answers #{type}", "Serve it as text/markdown; charset=utf-8.")
  end

  # A noindex for one crawler, which the policy does not say.
  defp unnamed_noindex(nil, _expected, _found, _path), do: []

  defp unnamed_noindex(_policy, expected, found, path) do
    if RobotsTag.noindex?(found) do
      []
    else
      for agent <- Map.keys(found),
          agent != nil,
          RobotsTag.noindex?(found, agent),
          not RobotsTag.noindex?(expected, agent),
          do:
            {"#{path} says noindex to #{agent}, which the policy does not say",
             ~s(Add robots_tag: ["#{agent}: noindex"] to the policy's rule for #{path}, or remove it from the page.)}
    end
  end

  defp expected_robots_tag(nil, _path), do: %{}

  defp expected_robots_tag(policy, path),
    do: policy |> Signpost.Policy.robots_tag(path) |> RobotsTag.parse()

  # The directives in the page's X-Robots-Tag headers and its <meta> tags.
  defp found_robots_tag(response, expected) do
    from_headers = response |> header_values("x-robots-tag") |> RobotsTag.parse()

    from_meta =
      with true <- response.status == 200,
           true <- String.starts_with?(header(response, "content-type") || "", "text/html"),
           {:ok, document} <- Floki.parse_document(response.body) do
        RobotsTag.from_meta(document, Enum.reject(Map.keys(expected), &is_nil/1))
      else
        _ -> %{}
      end

    RobotsTag.merge(from_headers, from_meta)
  end

  defp indexing_problems(settings, expected, found, path),
    do:
      noindex_problems(settings, RobotsTag.noindex?(found), path) ++
        missing_robots_tag(expected, found, path)

  defp noindex_problems(%{index: false}, false = _noindex?, path),
    do: [
      {"the policy says index: false, but #{path} sends no noindex",
       "Serve the page through plug Signpost, which sends X-Robots-Tag: noindex, or add <meta name=\"robots\" content=\"noindex\">."}
    ]

  defp noindex_problems(%{index: index, search: true}, true = _noindex?, path)
       when index != false,
       do: [
         {"#{path} says noindex, but the policy lets search engines list it",
          "Remove the noindex from the page, or set index: false for #{path} in the policy if it is meant."}
       ]

  defp noindex_problems(_settings, _noindex?, _path), do: []

  # The policy's robots_tag directives that the page does not send.
  defp missing_robots_tag(expected, found, path) do
    missing =
      for {agent, directives} <- expected,
          directive <- directives,
          directive != "noindex",
          directive not in RobotsTag.for_agent(found, agent),
          do: if(agent, do: "#{agent}: #{directive}", else: directive)

    if missing == [],
      do: [],
      else: [
        {"#{path} does not send the policy's X-Robots-Tag #{Enum.join(missing, ", ")}",
         "Serve the page through plug Signpost, which sends it."}
      ]
  end

  # Whether a search engine's crawler may fetch the page, by robots.txt as
  # served. Googlebot stands for them: it reads User-agent: * unless a
  # group names it.
  defp crawlable?({:ok, %{status: 200, body: body}}, path),
    do: body |> Parser.parse() |> Parser.allowed?("Googlebot", path)

  defp crawlable?(_robots, _path), do: true

  defp unreadable_fix(nil, path),
    do:
      "To keep #{path} out of results, let crawlers fetch it in robots.txt, so they read the noindex. If it only has to be private, the noindex does nothing and can go."

  defp unreadable_fix(_policy, path),
    do:
      "To keep #{path} out of results, set search: true, index: false for it in the policy: crawlers then fetch it and read noindex. If closing it to crawlers is enough, the noindex does nothing and can go."

  defp robots_status(status) when status == 429 or status >= 500,
    do:
      fail(
        :robots,
        "robots.txt answers #{status}, which crawlers read as a block",
        "Serve robots.txt with 200."
      )

  defp robots_status(status),
    do:
      warn(
        :robots,
        "robots.txt answers #{status}; crawlers treat it as missing",
        "Serve robots.txt with 200."
      )

  defp missing_robots(nil, _path),
    do: pass(:robots, "there is no robots.txt, so nothing is blocked")

  defp missing_robots(policy, path) do
    blocked? =
      Enum.any?(
        Signpost.Bots.checked(),
        &(not Signpost.Policy.allowed?(policy, Signpost.Policy.class(&1), path))
      )

    if blocked?,
      do:
        fail(
          :robots,
          "there is no robots.txt, but the policy blocks bots on #{path}",
          "Serve robots.txt from the policy."
        ),
      else: pass(:robots, "there is no robots.txt, and the policy blocks nothing on #{path}")
  end

  defp robots_open(parsed, path) do
    blocked = Enum.reject(Signpost.Bots.checked(), &Parser.allowed?(parsed, &1, path))

    if blocked == [],
      do: pass(:robots, "robots.txt lets every checked bot read #{path}"),
      else:
        fail(
          :robots,
          "robots.txt blocks #{path} for #{Enum.join(blocked, ", ")}",
          "If this is not on purpose, remove the Disallow rules or add an Allow for this path. " <>
            "If it is (for example, no AI training), state it in a Signpost.Policy and check with policy:."
        )
  end

  defp robots_by_policy(parsed, policy, path) do
    page = path |> String.split("?") |> hd()

    wrong =
      for bot <- Signpost.Bots.checked(),
          expected = Signpost.Policy.allowed?(policy, Signpost.Policy.class(bot), page),
          Parser.allowed?(parsed, bot, path) != expected,
          do: "#{bot} #{if expected, do: "is blocked", else: "is allowed"}"

    if wrong == [],
      do: pass(:robots, "robots.txt does what the policy says for #{path}"),
      else:
        fail(
          :robots,
          "on #{path}, against the policy: #{Enum.join(wrong, ", ")}",
          "Serve robots.txt from the policy (plug Signpost does), or bring it in line by hand."
        )
  end

  defp describe_signal_problems(problems) do
    Enum.map_join(problems, "; ", fn
      {:between_user_agents, value} ->
        "Content-Signal: #{value} stands between two User-agent lines"

      {:outside_group, value} ->
        "Content-Signal: #{value} is not inside a group with rules"
    end)
  end

  defp with_html(%{page: {:ok, %{status: 200, body: body}}}, _rule, fun) do
    {:ok, document} = Floki.parse_document(body)
    fun.(document)
  end

  defp with_html(ctx, rule, _fun), do: page_failed(rule, ctx)

  defp page_failed(rule, %{page: {:ok, %{status: status}}}),
    do: fail(rule, "the page answers #{status}", "Serve the page with 200.")

  defp page_failed(rule, %{page: {:error, reason}}),
    do: fail(rule, "the page could not be fetched: #{inspect(reason)}", "Serve the page.")

  defp content(document) do
    Enum.find_value(["main", "article"], document, fn selector ->
      case Floki.find(document, selector) do
        [] -> nil
        found -> found
      end
    end)
  end

  # Where the main content ends, counted in the characters of the page with
  # its tags removed but its inline scripts and styles kept.
  defp read_position(html) do
    lower = String.downcase(html)

    stop =
      Enum.find_value(["</main>", "</article>", "</body>"], byte_size(html), fn tag ->
        case :binary.match(lower, tag) do
          {at, _} -> at
          :nomatch -> nil
        end
      end)

    html
    |> binary_part(0, stop)
    |> String.replace(~r/<[^>]*>/, " ")
    |> squash()
    |> String.length()
  end

  defp squash(text), do: text |> String.replace(~r/\s+/u, " ") |> String.trim()

  defp markdown_url(uri) do
    %{uri | path: Signpost.Paths.markdown_path(uri.path || "/"), query: nil, fragment: nil}
    |> URI.to_string()
  end

  defp origin(uri), do: URI.to_string(%URI{scheme: uri.scheme, host: uri.host, port: uri.port})

  defp markdown_type?(type), do: type =~ ~r/^text\/markdown\s*;\s*charset=utf-8/i

  defp ok_type?({:ok, %{status: 200} = response}, test),
    do: test.(header(response, "content-type") || "")

  defp ok_type?(_other, _test), do: false

  defp acceptable_png?({:ok, %{status: 406}}), do: true

  defp acceptable_png?({:ok, %{status: 200} = response}),
    do: String.starts_with?(header(response, "content-type") || "", "text/html")

  defp acceptable_png?(_other), do: false

  defp vary_accept?({:ok, response}) do
    response
    |> header_values("vary")
    |> Enum.flat_map(&String.split(&1, ","))
    |> Enum.map(&(&1 |> String.trim() |> String.downcase()))
    |> Enum.any?(&(&1 in ["accept", "*"]))
  end

  defp vary_accept?(_other), do: false

  defp header(response, name), do: response |> header_values(name) |> List.first()

  defp header_values(%{headers: headers}, name) do
    for {key, value} <- headers, String.downcase(key) == name, do: value
  end

  defp pass(rule, detail), do: %Result{rule: rule, status: :pass, detail: detail}
  defp skip(rule, detail), do: %Result{rule: rule, status: :skip, detail: detail}
  defp warn(rule, detail, fix), do: %Result{rule: rule, status: :warn, detail: detail, fix: fix}
  defp fail(rule, detail, fix), do: %Result{rule: rule, status: :fail, detail: detail, fix: fix}
end
