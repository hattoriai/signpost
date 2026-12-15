defmodule Signpost.Policy do
  @moduledoc """
  What agents and crawlers may do on each part of a site, stated once, in
  the way a Phoenix router states routes. The plug, `robots.txt`, and the
  checks all read it.

      defmodule MyAppWeb.AgentPolicy do
        use Signpost.Policy

        # Every path, unless a rule below says otherwise. Required.
        defaults search: true, ai_input: true, ai_train: false

        path "/", markdown: true
        path "/about", markdown: true
        path "/pricing", markdown: true
        path "/docs/*", markdown: true, ai_train: true, examples: ["/docs/install"]
        path "/stories/*", ai_input: false
        disallow "/admin/*"

        sitemap "https://example.com/sitemap.xml"
        llms_txt {:priv, :my_app, "llms.txt"}
        markdown skip: ["footer", ".cookie-banner"]
      end

  ## The settings of a path

    * `:search` - search engines may index it (robots.txt for `*`).
    * `:ai_input` - AI search and answer bots may read it to answer
      people (`Signpost.Bots.search/0` and `user/0`).
    * `:ai_train` - models may be trained on it (`Signpost.Bots.training/0`
      and the training token).
    * `:index` - search engines may list it in their results. Default:
      `true`. `index: false` sends `X-Robots-Tag: noindex` with the page
      and its Markdown, and needs `search: true`: a crawler reads
      `noindex` only on a page it may fetch. See "Out of search results".
    * `:robots_tag` - more `X-Robots-Tag` values, as the header writes
      them: `["nosnippet"]` for every crawler, `["googlebot:
      max-snippet:0"]` for one. Default: `[]`. A longer pattern's list
      replaces a shorter one's.
    * `:markdown` - serve it as Markdown too, with its Link headers.
      Default: `false`, so you choose the pages. `true` makes the
      Markdown from the HTML the page renders. `{Module, :function}`
      makes it from your function, for a page whose HTML is a shell that
      JavaScript fills in (see "Markdown from a function").
    * `:examples` - for a `*` pattern: real paths under it, which the
      checks visit. The checks also find paths in the sitemap.

  `defaults` must set `:search`, `:ai_input` and `:ai_train`: Signpost never
  chooses your policy. `priv/prompts/policy.md` has the questions to ask.

  ## Patterns, and which rule wins

  A pattern is written as a Phoenix route: a path (`"/about"`), a path
  with named segments (`"/stories/:id"`, `"/:story_id"`: one segment, with
  no dot), or a path that ends in `*` (`"/docs/*"`: everything below
  `/docs/`). For a path, every rule whose
  pattern matches applies, from the shortest pattern to the longest, over
  `defaults`. A longer pattern changes only what it names, as in
  robots.txt, where the longest rule wins.

  `disallow "/admin/*"` is `path "/admin/*", search: false, ai_input:
  false, ai_train: false, markdown: false`: no crawler reads it.

  ## Out of search results

  `search: false` closes a path in robots.txt: crawlers do not fetch it.
  It does not keep the path out of search results. A search engine that
  finds a link to it may list its address, without a snippet, because it
  never reads the page that would say no.

  To keep a page out of results, let crawlers fetch it and tell them not
  to list it:

      path "/drafts/*", index: false, examples: ["/drafts/one"]

  The plug then sends `X-Robots-Tag: noindex` with every answer on those
  paths, the Markdown too; robots.txt does not change. `lint/1` reports
  `index: false` where `search` is false, and the checks report a page
  whose own `noindex` the policy does not say, or the other way round.

  `robots_tag:` sends other directives, for every crawler or for one:

      path "/stories/*", robots_tag: ["noimageindex", "googlebot: max-snippet:50"]

  Google and Bing read `X-Robots-Tag`; other crawlers may not. Signpost
  writes no other `<meta>` tags (description, Open Graph): those belong
  to your templates.

  ## Markdown from a function

  A page that a JavaScript app (React, Vue, Svelte) renders in the
  browser sends HTML with no content: agents, which do not run
  JavaScript, would get nothing. Give the page a function that writes its
  Markdown from your data:

      path "/stories/:id", markdown: {MyAppWeb.StoryMarkdown, :render}, examples: ["/stories/1"]

      defmodule MyAppWeb.StoryMarkdown do
        def render(conn) do
          case Stories.get_public(conn.host, conn.path_params["id"]) do
            nil -> :not_found
            story -> {:ok, "# \#{story.title}\\n\\n\#{story.summary}\\n"}
          end
        end
      end

  Signpost calls `function(conn)` before the router. In `conn`:

    * `request_path` is the page's path: `/stories/1`, also when the
      request was for `/stories/1.md`;
    * `path_params` has the pattern's named segments;
    * `host` is the request's host, for content that depends on it (a
      subdomain for each user);
    * the session is there if the endpoint fetched it before Signpost.

  The function returns `{:ok, markdown}`, or `:not_found`: the Markdown
  address then answers 404, and the page's own address is left to the
  app.

  Search engines still read the HTML. Where search matters, put the same
  content in the HTML the server sends, inside the element the app mounts
  on: the app replaces it, and you need no function.

  ## Without a module

  `new/1` makes the same policy from a keyword list, for a small site or a
  test.
  """

  alias Signpost.Bots
  alias Signpost.Paths
  alias Signpost.Robots

  @signals [:search, :ai_input, :ai_train]
  @settings @signals ++ [:index, :robots_tag, :markdown]

  defstruct defaults: %{},
            rules: [],
            sitemaps: [],
            llms_txt: nil,
            markdown: [],
            groups: []

  @type settings :: %{
          optional(:search) => boolean(),
          optional(:ai_input) => boolean(),
          optional(:ai_train) => boolean(),
          optional(:index) => boolean(),
          optional(:robots_tag) => [String.t()],
          optional(:markdown) => boolean() | {module(), atom()}
        }
  @type rule :: %{pattern: String.t(), settings: settings(), examples: [String.t()]}
  @type t :: %__MODULE__{
          defaults: settings(),
          rules: [rule()],
          sitemaps: [String.t()],
          llms_txt: nil | String.t() | {:file, Path.t()} | {:priv, atom(), Path.t()},
          markdown: keyword(),
          groups: [{[String.t()], [String.t()]}]
        }

  defmacro __using__(_opts) do
    quote do
      import Signpost.Policy,
        only: [
          defaults: 1,
          path: 1,
          path: 2,
          disallow: 1,
          sitemap: 1,
          llms_txt: 1,
          markdown: 1,
          group: 2
        ]

      Module.register_attribute(__MODULE__, :signpost, accumulate: true)
      @before_compile Signpost.Policy
    end
  end

  defmacro __before_compile__(env) do
    entries = env.module |> Module.get_attribute(:signpost) |> Enum.reverse()
    policy = build!(entries, env)

    for {:warning, message} <- lint(policy, functions: false),
        do: IO.warn("#{inspect(env.module)}: #{message}", Macro.Env.stacktrace(env))

    quote do
      @doc false
      def __signpost__, do: unquote(Macro.escape(policy))
    end
  end

  @doc "The settings of every path, unless a rule says otherwise."
  defmacro defaults(settings), do: put(:defaults, settings)

  @doc "A rule for the paths `pattern` matches."
  defmacro path(pattern, settings \\ []), do: put(:path, {pattern, settings})

  @doc "No crawler reads the paths `pattern` matches."
  defmacro disallow(pattern),
    do:
      put(
        :path,
        {pattern, [search: false, ai_input: false, ai_train: false, markdown: false]}
      )

  @doc "A sitemap's URL, for robots.txt and for the checks."
  defmacro sitemap(url), do: put(:sitemap, url)

  @doc "Serve `/llms.txt`: its text, `{:file, path}` or `{:priv, app, path}`."
  defmacro llms_txt(source), do: put(:llms_txt, source)

  @doc "Options of `Signpost.Markdown`: `:content`, `:skip`, `:images`, `:media`."
  defmacro markdown(opts), do: put(:markdown, opts)

  @doc ~S|A group of robots.txt of your own: `group ["Bingbot"], ["Crawl-delay: 1"]`.|
  defmacro group(agents, rules), do: put(:group, {agents, rules})

  defp put(kind, value) do
    quote do
      @signpost {unquote(kind), unquote(value)}
    end
  end

  @doc """
  A policy from a keyword list: `:defaults`, `:paths` (a list of
  `{pattern, settings}`), `:disallow` (patterns), `:sitemap`,
  `:llms_txt`, `:markdown` and `:groups`.

      Signpost.Policy.new(
        defaults: [search: true, ai_input: true, ai_train: false],
        paths: [{"/", markdown: true}, {"/docs/*", markdown: true, ai_train: true}],
        disallow: ["/admin/*"]
      )
  """
  @spec new(keyword()) :: t()
  def new(opts) do
    opts =
      Keyword.validate!(opts, [
        :defaults,
        paths: [],
        disallow: [],
        sitemap: [],
        llms_txt: nil,
        markdown: [],
        groups: []
      ])

    entries =
      [{:defaults, Keyword.fetch!(opts, :defaults)}] ++
        Enum.map(opts[:paths], &{:path, &1}) ++
        Enum.map(
          opts[:disallow],
          &{:path, {&1, [search: false, ai_input: false, ai_train: false, markdown: false]}}
        ) ++
        Enum.map(List.wrap(opts[:sitemap]), &{:sitemap, &1}) ++
        if(opts[:llms_txt], do: [{:llms_txt, opts[:llms_txt]}], else: []) ++
        [{:markdown, opts[:markdown]}] ++
        Enum.map(opts[:groups], &{:group, &1})

    build!(entries, nil)
  end

  @doc "The policy of a module that uses `Signpost.Policy`, or a policy as it is."
  @spec fetch(module() | t()) :: t()
  def fetch(%__MODULE__{} = policy), do: policy
  def fetch(module) when is_atom(module), do: module.__signpost__()

  defp build!(entries, env) do
    defaults = defaults!(entries, env)

    rules = for {:path, {pattern, settings}} <- entries, do: rule!(pattern, settings, env)

    %__MODULE__{
      defaults:
        defaults
        |> Map.put_new(:markdown, false)
        |> Map.put_new(:index, true)
        |> Map.put_new(:robots_tag, []),
      rules: rules,
      sitemaps: for({:sitemap, url} <- entries, do: url),
      llms_txt:
        entries
        |> Enum.filter(&match?({:llms_txt, _}, &1))
        |> List.last()
        |> then(&(&1 && elem(&1, 1))),
      markdown: Enum.flat_map(for({:markdown, opts} <- entries, do: opts), & &1),
      groups: for({:group, group} <- entries, do: group)
    }
  end

  defp defaults!(entries, env) do
    defaults =
      case for({:defaults, settings} <- entries, do: settings) do
        [settings] ->
          settings!(settings, env, "defaults")

        [] ->
          raise_compile(
            env,
            "set the defaults: `defaults search: ..., ai_input: ..., ai_train: ...`"
          )

        _many ->
          raise_compile(env, "set the defaults once")
      end

    missing = @signals -- Map.keys(defaults)

    if missing != [] do
      raise_compile(
        env,
        "the defaults must decide #{Enum.join(missing, ", ")}. Signpost does not choose your policy: " <>
          "see deps/signpost/priv/prompts/policy.md"
      )
    end

    defaults
  end

  defp rule!(pattern, settings, env) do
    unless is_binary(pattern) and String.starts_with?(pattern, "/"),
      do: raise_compile(env, "a pattern starts with /: #{inspect(pattern)}")

    {examples, settings} = Keyword.pop(settings, :examples, [])
    %{pattern: pattern, settings: settings!(settings, env, pattern), examples: examples}
  end

  defp valid_setting?(:markdown, {module, function}), do: is_atom(module) and is_atom(function)
  defp valid_setting?(:robots_tag, values), do: is_list(values)
  defp valid_setting?(_key, value), do: is_boolean(value)

  defp expected(:markdown), do: "true, false or {Module, :function}"
  defp expected(:robots_tag), do: ~s(a list of X-Robots-Tag values, as ["nosnippet"])
  defp expected(_key), do: "true or false"

  # Each value parses, and none says noindex to every crawler: index: false
  # says that, and the checks read it there.
  defp robots_tag!(values, env, where) do
    for value <- values do
      case Signpost.RobotsTag.parse_entry(value) do
        {:ok, {nil, directives}} -> every_crawler!(value, directives, env, where)
        {:ok, _for_one_crawler} -> :ok
        {:error, message} -> raise_compile(env, "#{where}: robots_tag: #{message}")
      end
    end
  end

  defp every_crawler!(value, directives, env, where) do
    if "noindex" in directives,
      do: raise_compile(env, "#{where}: write index: false, not #{inspect(value)} in robots_tag")
  end

  defp settings!(settings, env, where) do
    unknown = Keyword.keys(settings) -- @settings

    if unknown != [],
      do:
        raise_compile(
          env,
          "#{where}: unknown settings #{inspect(unknown)}; use #{inspect(@settings)}"
        )

    for {key, value} <- settings,
        not valid_setting?(key, value),
        do: raise_compile(env, "#{where}: #{key} is #{expected(key)}, not #{inspect(value)}")

    if values = settings[:robots_tag], do: robots_tag!(values, env, where)

    Map.new(settings)
  end

  defp raise_compile(nil, message), do: raise(ArgumentError, message)

  defp raise_compile(env, message),
    do:
      raise(CompileError,
        file: env.file,
        line: env.line,
        description: "Signpost.Policy: " <> message
      )

  @doc """
  The settings for `path`: the defaults, then every rule that matches, from
  the shortest pattern to the longest.
  """
  @spec settings(t(), String.t()) :: settings()
  def settings(%__MODULE__{} = policy, path) do
    policy.rules
    |> Enum.filter(&Paths.matches?(path, [&1.pattern]))
    |> Enum.sort_by(&specificity(&1.pattern))
    |> Enum.reduce(policy.defaults, &Map.merge(&2, &1.settings))
  end

  @doc "Whether `path` is served as Markdown too."
  @spec markdown?(t(), String.t()) :: boolean()
  def markdown?(policy, path), do: markdown_source(policy, path) != false

  @doc """
  The values of the named segments in `path`, from every rule that
  matches it, the longer pattern last.
  """
  @spec params(t(), String.t()) :: %{String.t() => String.t()}
  def params(%__MODULE__{} = policy, path) do
    policy.rules
    |> Enum.sort_by(&specificity(&1.pattern))
    |> Enum.reduce(%{}, fn rule, acc ->
      case Paths.params(rule.pattern, path) do
        {:ok, params} -> Map.merge(acc, params)
        :error -> acc
      end
    end)
  end

  @doc """
  Where the Markdown of `path` comes from: `:html` (the page's HTML),
  `{module, function}`, or `false` when it is not served as Markdown.
  """
  @spec markdown_source(t(), String.t()) :: :html | {module(), atom()} | false
  def markdown_source(policy, path) do
    case Map.get(settings(policy, path), :markdown, false) do
      true -> :html
      false -> false
      {module, function} -> {module, function}
    end
  end

  @doc """
  The `X-Robots-Tag` lines of `path`: `noindex` where it may not be
  listed (`index: false`), then its `robots_tag` values. Empty for most
  paths.

      iex> policy = Signpost.Policy.new(
      ...>   defaults: [search: true, ai_input: true, ai_train: false],
      ...>   paths: [{"/drafts/*", index: false, robots_tag: ["googlebot: nosnippet"]}]
      ...> )
      iex> Signpost.Policy.robots_tag(policy, "/drafts/one")
      ["noindex", "googlebot: nosnippet"]
      iex> Signpost.Policy.robots_tag(policy, "/about")
      []
  """
  @spec robots_tag(t(), String.t()) :: [String.t()]
  def robots_tag(%__MODULE__{} = policy, path) do
    settings = settings(policy, path)
    Signpost.RobotsTag.lines(Map.get(settings, :index, true), Map.get(settings, :robots_tag, []))
  end

  @doc """
  Whether bots of `class` may read `path` under the policy: `:everyone`
  (`User-agent: *`), `:ai_search` (search bots and user fetchers) or
  `:training`.
  """
  @spec allowed?(t(), :everyone | :ai_search | :training, String.t()) :: boolean()
  def allowed?(policy, class, path), do: allowed_by(settings(policy, path), class)

  defp allowed_by(settings, :everyone), do: settings.search
  defp allowed_by(settings, :ai_search), do: settings.search and settings.ai_input
  defp allowed_by(settings, :training), do: settings.ai_train

  @doc "The class of a bot's user-agent token, by `Signpost.Bots`."
  @spec class(String.t()) :: :everyone | :ai_search | :training
  def class(agent) do
    cond do
      agent in Bots.training() or agent == Bots.training_token() -> :training
      agent in Bots.search() or agent in Bots.user() -> :ai_search
      true -> :everyone
    end
  end

  # A longer pattern is more specific; an exact path wins over a * of the same length.
  # More literal segments is more specific, then more literal text, then
  # an exact pattern over a * one, then fewer named segments.
  defp specificity(pattern) do
    segments = pattern |> String.split("/") |> Enum.reject(&(&1 == ""))
    literal = Enum.reject(segments, &(&1 == "*" or String.starts_with?(&1, ":")))
    named = Enum.count(segments, &String.starts_with?(&1, ":"))
    {length(literal), String.length(Enum.join(literal)), not wildcard?(pattern), -named}
  end

  defp wildcard?(pattern), do: String.ends_with?(pattern, "*")
  defp named?(pattern), do: String.contains?(pattern, "/:")

  # A pattern that stands for many paths: the checks visit its examples.
  defp many?(pattern), do: wildcard?(pattern) or named?(pattern)

  @doc """
  The `robots.txt` the policy asks for. Bots in a class get their own group
  only when the class reads something `*` does not, or does not read
  something `*` does. Each group carries the defaults' Content Signals,
  except that a group of AI search bots or training bots that may read
  some paths says yes to its own use: `ai-input=yes` or `ai-train=yes`.
  Its `Allow` and `Disallow` lines say where.
  """
  @spec robots(t()) :: String.t()
  def robots(%__MODULE__{} = policy) do
    classes = [
      {:everyone, ["*"]},
      {:ai_search, Bots.search() ++ Bots.user()},
      {:training, [Bots.training_token() | Bots.training()]}
    ]

    groups =
      for {class, agents} <- classes, class == :everyone or differs?(policy, class) do
        {agents, [signal(policy, class) | lines(policy, class)]}
      end

    Robots.render_groups(groups ++ policy.groups, policy.sitemaps)
  end

  # The defaults' signals. A group of AI search bots, or of training bots,
  # that may read some paths says yes to its use on them: its Allow and
  # Disallow lines say which.
  defp signal(policy, class) do
    opened? = Enum.any?(sample_paths(policy) ++ paths(policy), &allowed?(policy, class, &1))

    signals =
      case class do
        :ai_search when opened? -> %{policy.defaults | ai_input: true}
        :training when opened? -> %{policy.defaults | ai_train: true}
        _class -> policy.defaults
      end

    Robots.content_signal(Enum.map(@signals, &{&1, signals[&1]}))
  end

  defp differs?(policy, class) do
    policy
    |> sample_paths()
    |> Enum.any?(&(allowed?(policy, class, &1) != allowed?(policy, :everyone, &1)))
  end

  # A path for each rule, and for what lies below a named segment.
  # The defaults' own sample: a path no rule names, so that a class that
  # differs from `*` only in the defaults still gets its group.
  defp sample_paths(policy) do
    ["/", "/signpost-default-sample" | Enum.map(policy.rules, &sample(&1.pattern))] ++
      for rule <- policy.rules, {_line, path} <- below(rule.pattern), do: path
  end

  defp verb(policy, class, path),
    do: if(allowed?(policy, class, path), do: "Allow", else: "Disallow")

  defp lines(policy, class) do
    base = if allowed_by(policy.defaults, class), do: "Allow: /", else: "Disallow: /"

    rules =
      policy.rules
      |> Enum.sort_by(&specificity(&1.pattern))
      |> Enum.flat_map(fn rule ->
        # Without this rule, the shorter ones give the answer: when it is the
        # same, the rule's lines say nothing, and are left out.
        without = %{policy | rules: List.delete(policy.rules, rule)}
        path = sample(rule.pattern)
        verb = verb(policy, class, path)

        own =
          if verb == verb(without, class, path),
            do: [],
            else: Enum.map(robots_paths(rule.pattern), &"#{verb}: #{&1}")

        # The rule's own lines match the paths below it too ("/*$" matches
        # "/a/b"): where those paths get another answer, a longer line says so.
        below =
          for {line, below_path} <- below(rule.pattern),
              own != [],
              verb(policy, class, below_path) != verb,
              do: "#{verb(policy, class, below_path)}: #{line}"

        own ++ below
      end)

    llms = if base == "Disallow: /" and class == :ai_search, do: ["Allow: /llms.txt"], else: []
    [base | rules] ++ llms
  end

  @doc """
  The robots.txt paths of a pattern: a `*` pattern is its prefix; a page is
  itself, with a query, and its Markdown. robots.txt cannot say "one
  segment", so a named segment becomes `*`, which matches more (`/*$`
  matches `/` too); a longer line gives the paths below the pattern their
  own rule, and `lint/1` reports where robots.txt still differs from the
  policy.

      iex> Signpost.Policy.robots_paths("/docs/*")
      ["/docs/"]
      iex> Signpost.Policy.robots_paths("/")
      ["/$", "/?", "/index.md$"]
      iex> Signpost.Policy.robots_paths("/about")
      ["/about$", "/about?", "/about.md$"]
      iex> Signpost.Policy.robots_paths("/stories/:id")
      ["/stories/*$", "/stories/*?", "/stories/*.md$"]
  """
  @spec robots_paths(String.t()) :: [String.t()]
  def robots_paths(pattern) do
    robots = Regex.replace(~r{/:[^/]+}, pattern, "/*")

    if wildcard?(pattern),
      do: [String.trim_trailing(robots, "*")],
      else: ["#{robots}$", "#{robots}?", "#{Paths.markdown_path(robots)}$"]
  end

  # robots.txt's * matches / too: "/*$" for "/:story" also matches
  # "/a/b". A longer line gives the paths below the pattern their own rule.
  defp below(pattern) do
    if named?(pattern) and not wildcard?(pattern),
      do: [
        {Regex.replace(~r{/:[^/]+}, pattern, "/*") <> "/*", sample(pattern) <> "/signpost-sample"}
      ],
      else: []
  end

  # A path a pattern stands for: itself, or a path below its prefix.
  defp sample(pattern) do
    pattern = Regex.replace(~r{/:[^/]+}, pattern, "/signpost-sample")

    if String.ends_with?(pattern, "*"),
      do: String.trim_trailing(pattern, "*") <> "signpost-sample",
      else: pattern
  end

  @doc """
  Paths to check: every exact pattern, and the examples of each `*`
  pattern. Paths not served as Markdown are included: their robots rules
  are checked too.
  """
  @spec paths(t()) :: [String.t()]
  def paths(%__MODULE__{} = policy) do
    policy.rules
    |> Enum.flat_map(fn rule ->
      if many?(rule.pattern), do: rule.examples, else: [rule.pattern]
    end)
    |> Enum.uniq()
  end

  @doc """
  Problems the policy has on its own, with no app running, as
  `{:error | :warning, message}`:

    * the same pattern twice;
    * an example that its pattern does not match;
    * a `*` pattern with no examples (the checks can test it only through
      the sitemap);
    * `ai_input: true` where `search` is false (search and answer bots
      read only what search engines may);
    * `index: false` where `search` is false: crawlers that may not fetch
      the page never read its `noindex`;
    * a `robots_tag` directive that neither Google nor Bing documents;
    * a robots.txt that does not say what the policy says, as a crawler
      reads it;
    * a `markdown: {Module, :function}` that does not exist (left out with
      `functions: false`, as at compile time, when the module may not be
      compiled yet).
  """
  @spec lint(t(), keyword()) :: [{:error | :warning, String.t()}]
  def lint(%__MODULE__{} = policy, opts \\ []) do
    duplicates =
      policy.rules
      |> Enum.frequencies_by(& &1.pattern)
      |> Enum.filter(fn {_, n} -> n > 1 end)
      |> Enum.map(fn {pattern, _} -> {:error, "#{pattern} has more than one rule"} end)

    examples =
      for rule <- policy.rules,
          example <- rule.examples,
          not Paths.matches?(example, [rule.pattern]),
          do: {:error, "the example #{example} is not under #{rule.pattern}"}

    no_examples =
      for %{pattern: pattern, examples: [], settings: %{markdown: markdown}} <- policy.rules,
          markdown != false,
          many?(pattern),
          do:
            {:warning,
             "#{pattern} has no examples: the checks find its pages only in the sitemap"}

    input_without_search =
      for %{pattern: pattern, settings: %{ai_input: true}} <- policy.rules,
          not settings(policy, sample(pattern)).search,
          do: {:warning, "#{pattern}: ai_input: true has no effect where search is false"}

    index_without_search =
      for {where, settings, path} <- index_rules(policy),
          settings[:index] == false,
          not settings(policy, path).search,
          do:
            {:error,
             "#{where}: index: false needs search: true; crawlers that may not fetch a page " <>
               "never read its noindex, and may list its address from links"}

    unknown_directives =
      for {where, settings, _path} <- index_rules(policy),
          directive <- Signpost.RobotsTag.unknown(Map.get(settings, :robots_tag, [])),
          do:
            {:warning,
             "#{where}: robots_tag #{inspect(directive)} is not a directive Google or Bing documents"}

    functions =
      if Keyword.get(opts, :functions, true) do
        for %{pattern: pattern, settings: %{markdown: {module, function}}} <- policy.rules,
            not (Code.ensure_loaded?(module) and function_exported?(module, function, 1)),
            do: {:error, "#{pattern}: #{inspect(module)}.#{function}/1 does not exist"}
      else
        []
      end

    duplicates ++
      examples ++
      no_examples ++
      functions ++
      input_without_search ++
      index_without_search ++ unknown_directives ++ robots_problems(policy)
  end

  # The defaults and each rule, with the settings each names itself, and a
  # path it stands for.
  defp index_rules(policy) do
    [{"defaults", policy.defaults, "/signpost-default-sample"}] ++
      for rule <- policy.rules, do: {rule.pattern, rule.settings, sample(rule.pattern)}
  end

  # The generated robots.txt, read back by a crawler's rules, against the policy.
  defp robots_problems(policy) do
    parsed = policy |> robots() |> Robots.Parser.parse()
    agents = [{"*", :everyone}, {"OAI-SearchBot", :ai_search}, {"GPTBot", :training}]

    paths = sample_paths(policy) ++ paths(policy)

    for path <- Enum.uniq(paths),
        {agent, class} <- agents,
        Robots.Parser.allowed?(parsed, agent, path) != allowed?(policy, class, path) do
      {:error, "robots.txt does not say what the policy says for #{agent} on #{path}"}
    end
  end
end
