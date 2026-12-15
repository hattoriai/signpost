# Changelog

All notable changes to Signpost are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and Signpost follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `index: false`, to keep a path out of search results: the plug sends
  `X-Robots-Tag: noindex` with every answer on it, its Markdown too, and
  leaves it open in robots.txt so crawlers can read that. `search: false`
  only closes a path in robots.txt, and a search engine may still list
  its address from links.
- `robots_tag:`, for other `X-Robots-Tag` directives, for every crawler
  (`"nosnippet"`) or for one (`"googlebot: max-snippet:50"`).
  `Signpost.Policy.robots_tag/2` gives the lines for a path, and
  `Signpost.RobotsTag` reads and writes the header and `<meta
  name="robots">`.
- `Signpost.Policy.lint/1` reports `index: false` where `search` is
  false, as an error, and a `robots_tag` directive that neither Google
  nor Bing documents, as a warning.
- An `indexing` check rule: it fails on a page whose `noindex` the
  policy does not say, or the other way round, and on a missing
  `robots_tag` value. It warns about a `noindex` that robots.txt hides
  from crawlers. It runs on every page, also without a policy.

### Changed

- `mix signpost.check` and `Signpost.Test` run 11 rules on a page served
  as Markdown, and 4 on others: the new `indexing` rule.

## [0.1.1]

### Fixed

- robots.txt: a group of AI search bots, or of training bots, that
  differs from `User-agent: *` only in the defaults now gets its group.
  Before, a policy such as `defaults ai_input: false` with a few pages
  open to AI search left the group out, and those bots read the whole
  site under `*`. Found by moving indie.camera to Signpost.
- robots.txt leaves out the lines that shorter rules already say.

### Added

- `url: {module, function}`, such as `{MyAppWeb.Endpoint, :url}`, for
  absolute links from the endpoint's configuration instead of the request.

## [0.1.0]

### Added

- `Signpost.Policy`: what search engines, AI search bots and AI training
  bots may do on each path, written as a router writes routes, with `*`
  patterns. A policy that does not decide AI training does not compile.
- `Signpost`, a plug: pages as Markdown at their `.md` address and on
  `Accept: text/markdown` (by q-value, with `Vary` and 406), the
  alternate `Link` header and `<link>` tag, the canonical `Link` on the
  Markdown, and `robots.txt` and `llms.txt` from the policy, with a
  `Cache-Control` of one hour that `cache_control:` changes.
- `Signpost.Markdown`: HTML into Markdown, from `<main>`, without
  navigation, scripts or what you mark to skip.
- `Signpost.Check`: the rules of the agent visibility checker, held to
  the policy page by page. `Signpost.Test.assert_policy/3` runs them
  through your endpoint in tests; `mix signpost.check` runs them on a
  live site, or on the policy alone with `--static`.
- Prompts for coding agents: `mix signpost.prompt setup | policy |
  llms_txt | fix`, with `--copy`, and `mix signpost.check --prompt`.
- `mix signpost.gen.llms_txt`, a first draft of `llms.txt` from the pages.
- Patterns written as routes, with named segments (`"/stories/:id"`).
- `markdown: {Module, :function}`, for pages a JavaScript app renders:
  the function gets the `conn`, with the page's path, its named segments
  and the host, and returns the Markdown.
- `policy: {Module, :function}`, for a policy for each host.
