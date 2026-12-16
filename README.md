# Signpost

![Signpost — Agent visibility for Phoenix](https://raw.githubusercontent.com/hattoriai/signpost/main/media/banner.png)

<p>
  <a href="https://hex.pm/packages/signpost">
    <img alt="Hex Version" src="https://img.shields.io/hexpm/v/signpost.svg">
  </a>
  <a href="https://hexdocs.pm/signpost">
    <img src="https://img.shields.io/badge/docs-hexdocs-blue" alt="HexDocs">
  </a>
  <a href="https://github.com/hattoriai/signpost/actions">
    <img alt="CI Status" src="https://github.com/hattoriai/signpost/actions/workflows/ci.yml/badge.svg">
  </a>
</p>

**Show AI agents the way through your Phoenix app: what they may read,
in a form they read well, and a test that proves it.**

People now ask Claude, ChatGPT and Perplexity about your product before
they visit it. Coding agents read your docs to use your library. Each of
them fetches your pages, and each does better with Markdown than with a
page of HTML, scripts and navigation. Some of them also train models on
what they read, which you may want, or not, part by part.

Signpost does it from one policy that you write as a Phoenix router
writes routes:

```elixir
defmodule MyAppWeb.AgentPolicy do
  use Signpost.Policy

  defaults search: true, ai_input: true, ai_train: false

  path "/", markdown: true
  path "/pricing", markdown: true
  path "/docs/*", markdown: true, ai_train: true, examples: ["/docs/install"]
  path "/posts/*", ai_input: false, examples: ["/posts/hello"]
  disallow "/admin/*"

  sitemap "https://example.com/sitemap.xml"
  llms_txt {:priv, :my_app, "llms.txt"}
end
```

```elixir
# lib/my_app_web/endpoint.ex, before the router
plug Signpost, policy: MyAppWeb.AgentPolicy
```

From that, for each page the policy serves as Markdown:

* **Markdown at the same address.** `/pricing.md`, or `/pricing` with
  `Accept: text/markdown`, gives the page as Markdown, made from the HTML
  the page renders. Your templates do not change.
* **Links that say where it is.** `<link rel="alternate"
  type="text/markdown">` in the `<head>`, and the same as a `Link` header,
  so an agent finds it without a guess.
* **Content negotiation done right.** By q-value, with `Vary: Accept`
  and a 406 when neither type is acceptable. The User-Agent plays no part.

And for the site:

* **`robots.txt` from the policy.** Search engines, AI search bots and
  AI training bots each get the rules the policy gives them, path by path,
  with Cloudflare's `Content-Signal` and the IETF training token.
* **`llms.txt`**, the short guide an agent reads first.

### Check it, three ways

Signpost checks every rule of the [agent visibility
checker](https://agent-visibility-check.netlify.app/) by Evil Martians,
and holds each page to the policy for its path. It adds one rule of its
own: a page that says `noindex` must be one crawlers may fetch, or they
never read it. On the checker's page you can
check any live site by hand, and copy a prompt to fix it.

1. **The policy alone, with nothing running**, in CI before a deploy:

   ```sh
   mix signpost.check --policy MyAppWeb.AgentPolicy --static
   ```

   A policy that does not decide AI training does not compile. A rule
   that two patterns give, an example outside its pattern, an `llms.txt`
   that links to a page the policy closes: each is reported.

2. **Every page, rendered through your endpoint**, in your tests:

   ```elixir
   test "agents can read the site as the policy says" do
     Signpost.Test.assert_policy(MyAppWeb.Endpoint, MyAppWeb.AgentPolicy)
   end
   ```

   It checks each exact path, the `examples:` of each `*` pattern, and
   pages the sitemap lists under it. No server, no network.

3. **The live site**, after a deploy:

   ```sh
   mix signpost.check --policy MyAppWeb.AgentPolicy https://example.com
   mix signpost.check --policy MyAppWeb.AgentPolicy https://example.com /pricing "/docs/*"
   ```

   This catches what only production has: a CDN that drops `Vary`, a
   static `robots.txt` served before the plug, a proxy that changes the
   body.

### Prompts for your coding agent

Some of the work is not code: your policy is your decision, and
`llms.txt` needs words only someone who knows the site can write.
Signpost ships the prompts, filled in with your app, ready to paste into
Claude Code, Codex, Cursor or any other agent:

```sh
mix signpost.prompt setup --copy      # add Signpost to this app, end to end
mix signpost.prompt policy --copy     # the questions to ask the site's owner
mix signpost.prompt llms_txt --copy   # write /llms.txt
mix signpost.check https://example.com --prompt --copy   # fix what failed
```

### When something smaller fits

A site with one page and no policy to state can serve a static
`robots.txt` and `llms.txt` from `priv/static`, and stop there. Signpost
is for sites where different parts have different rules, and where you
want a test to say so.

## Install

You need Elixir 1.17+ and Plug 1.15+. Signpost works in any Plug app; it
does not need Phoenix.

```elixir
{:signpost, "~> 0.1"}
```

Then, in `.formatter.exs`, so the policy is formatted without
parentheses:

```elixir
import_deps: [:signpost]
```

Or let your coding agent do all of it: `mix signpost.prompt setup --copy`.

## The policy

Every path has four settings that the policy must decide, or inherit
from `defaults`:

| Setting | It says | Read by |
| --- | --- | --- |
| `search` | Search engines may index it. | `User-agent: *` |
| `ai_input` | AI search and answer tools may read it to answer people. | OAI-SearchBot, Claude-SearchBot, PerplexityBot, ChatGPT-User, Claude-User, Perplexity-User and others (`Signpost.Bots.search/0`, `user/0`) |
| `ai_train` | Models may be trained on it. | GPTBot, ClaudeBot, Google-Extended, Applebot-Extended, CCBot, Bytespider and others (`Signpost.Bots.training/0`), and the `__usage_ai-training` token |
| `markdown` | Serve it as Markdown too. | Agents that ask for it |

And two that keep a page out of search results, or limit how it is
shown there. They change no line of `robots.txt`:

| Setting | It says | Sent as |
| --- | --- | --- |
| `index` | Search engines may list it in results. `true` unless you say otherwise. | `X-Robots-Tag: noindex` where it is `false` |
| `robots_tag` | Other directives, for every crawler (`"nosnippet"`) or for one (`"googlebot: max-snippet:50"`). | `X-Robots-Tag` |

`defaults` must set `search`, `ai_input` and `ai_train`. Signpost does
not choose them for you; the policy will not compile without them.
`markdown` is `false` unless you say otherwise, so you choose the pages.

A pattern is a path (`"/pricing"`) or a prefix with `*` (`"/docs/*"`).
Every rule that matches a path applies, from the shortest pattern to the
longest, and a longer pattern changes only what it names. In the policy
above, `/docs/install` is served as Markdown and open to training, and
everything else keeps the defaults.

`disallow "/admin/*"` closes a path to every crawler. `markdown skip:
[".cookie-banner"]` leaves parts of every page out of the Markdown, and
`data-signpost="skip"` on an element leaves out that element.

### What robots.txt can and cannot do

`robots.txt` and `Content-Signal` are requests. OpenAI, Anthropic,
Google and Perplexity say their crawlers honour them; not every crawler
does. Tools that fetch a page because a person asked for it
(ChatGPT-User, Claude-User) may not read `robots.txt` at all. Blocking
`Google-Extended` stops Gemini training, but not AI Overviews in Google
Search, which follow Googlebot.

### Out of search results

`search: false` closes a path in `robots.txt`, and that is all it does.
A search engine that finds a link to a closed page can still list its
address, without a snippet, because it never fetches the page that would
say no. To keep a page out of the results, let crawlers fetch it and
tell them not to list it:

```elixir
path "/drafts/*", index: false, examples: ["/drafts/welcome"]
path "/stories/*", robots_tag: ["noimageindex", "googlebot: max-snippet:50"]
```

The plug sends `X-Robots-Tag: noindex` with every answer under
`/drafts/`, its Markdown too, and keeps any `X-Robots-Tag` your app
sends. Google and Bing read `X-Robots-Tag`; other crawlers may not.

The checks hold each side to the other:

* `mix signpost.check --static` reports `index: false` where `search` is
  false: the `noindex` could never be read.
* The `indexing` rule fails on a page that says `noindex`, in its header
  or in `<meta name="robots">`, where the policy lets search engines list
  it; on a page with `index: false` that sends no `noindex`; and on a page
  missing a `robots_tag` value. A `noindex` that `robots.txt` hides is a
  warning, with or without a policy.

Signpost writes no other `<meta>` tags. A page's description, Open Graph
and Twitter cards are its content; your templates write them.

## LiveView

A LiveView page works as any other page. An agent asks for it over plain
HTTP, without JavaScript or a WebSocket, so it gets the first render, the
one the endpoint sends before the page connects. Signpost turns that
render into Markdown.

What is not in that render, an agent does not see:

* data loaded only `if connected?(socket)`;
* `assign_async/3` and `start_async/3`: they start only when the page
  connects, so the first render has their loading state;
* what appears only after an event, such as a tab or a "show more".

Load the content that agents should read in `mount/3` or
`handle_params/3` without those conditions. The `server_html` check
fails on a page whose first render has too little text. Signpost's own
tests run a Phoenix endpoint with LiveView pages, and check all of this.

## Pages a JavaScript app renders

A route that serves a React (or Vue, or Svelte) app sends HTML with no
content until JavaScript runs, and agents do not run it. Two ways to give
them the content, both on the server:

* **Put it in the HTML.** The controller renders the same content inside
  the element the app mounts on. The app replaces it in the browser;
  agents and search engines read it. This needs no setting.
* **Give Signpost a function** that writes the page's Markdown from your
  data:

  ```elixir
  path "/stories/:id", markdown: {MyAppWeb.StoryMarkdown, :render}, examples: ["/stories/1"]
  ```

  ```elixir
  def render(conn) do
    case Stories.get_public(conn.host, conn.path_params["id"]) do
      nil -> :not_found
      story -> {:ok, "# #{story.title}\n\n#{story.summary}\n"}
    end
  end
  ```

  `conn.request_path` is the page's path, `conn.path_params` has the
  pattern's named segments, and `conn.host` is there for content that
  depends on it. Search engines still read the empty HTML; the checks
  warn about it, and do not fail.

Patterns are written as routes: `"/stories/:id"`, `"/:story_id"`,
`"/docs/*"`. robots.txt has no way to say "one segment", so Signpost
writes the closest rules it can, and `mix signpost.check --static`
reports where they still differ from the policy.

## A policy for each host

An app with a site for each user (`ana.example.com`) can give each host
its own policy, and so its own `robots.txt`:

```elixir
plug Signpost, policy: {MyAppWeb.AgentPolicy, :for_conn}

def for_conn(%Plug.Conn{host: "example.com"}), do: MyAppWeb.AgentPolicy.Main
def for_conn(_conn), do: MyAppWeb.AgentPolicy.UserSite
```

Return `nil` for a host Signpost should leave alone. Test each one:
`Signpost.Test.assert_policy(Endpoint, MyAppWeb.AgentPolicy.UserSite, host: "ana.example.com")`.

## Web servers and caches

`/robots.txt` and `/llms.txt` cannot be fingerprinted as assets are:
crawlers always ask for the same address. Their cache time is the
longest time a crawler can read your old policy after a deploy. Signpost
sends `Cache-Control: public, max-age=3600`; change it with
`cache_control:`, or set it to `false` to leave it to your own plug. A
CDN may keep a longer copy by its own rules, so purge both paths after a
change to the policy.

Signpost sends one `Vary: Accept, Accept-Encoding` line, so that Bandit
and Cowboy, which add `Vary: accept-encoding` when they compress, have
nothing to add. Its tests run on both. Behind a CDN that ignores `Vary`,
do not cache these pages by URL alone, or the CDN serves the Markdown to
browsers.

## License

MIT. See [LICENSE](https://github.com/hattoriai/signpost/blob/main/LICENSE).
