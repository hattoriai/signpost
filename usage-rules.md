# Signpost usage rules

Signpost makes a Plug or Phoenix app readable by AI agents, as a policy
says: Markdown for chosen pages, Link headers, robots.txt and llms.txt.

## The policy is the owner's decision

- Never choose `search`, `ai_input` or `ai_train` for the owner. Ask. Use
  `mix signpost.prompt policy` for the questions.
- Content that users publish (posts, photos, comments) needs an explicit
  answer on `ai_train`. Do not assume yes.
- Do not loosen a policy to make a check pass. A robots rule that fails
  on the live checker because the policy blocks a bot on purpose is
  correct.

## Writing a policy

- `use Signpost.Policy`, then `defaults search: ..., ai_input: ...,
  ai_train: ...`. All three are required.
- `path "/x", ...` for one page, `path "/x/*", ...` for everything below
  `/x/`. The longest matching pattern wins, setting by setting.
- Give every `*` pattern `examples:` with one or two real paths, so the
  checks can visit them.
- `markdown: true` only on pages that explain something: home, about,
  pricing, docs, FAQ. Not on forms or pages of pictures.
- `disallow "/admin/*"` for paths no crawler may read.
- `search: false` does not keep a page out of search results: it only
  closes it in robots.txt. To keep it out, use `index: false` (with
  `search: true`), so crawlers fetch the page and read `noindex`.
- Do not write `noindex` in templates for a page the policy covers: put
  `index: false` in the policy, and the plug sends it. Other directives
  go in `robots_tag:`, as `["googlebot: max-snippet:50"]`.
- Signpost does not write description or Open Graph tags; templates do.
- Add `import_deps: [:signpost]` to `.formatter.exs`.

## The plug

- `plug Signpost, policy: MyAppWeb.AgentPolicy` in the endpoint, after
  `Plug.Head` and before the router.
- Signpost serves `/robots.txt`. Remove `priv/static/robots.txt` and
  remove `robots.txt` from `Plug.Static`'s `only:` (or `static_paths/0`),
  or the static file wins.
- Do not add `<link rel="alternate" type="text/markdown">` to layouts:
  the plug adds it.
- Mark parts an agent does not need with `data-signpost="skip"`. Keep the
  content in one `<main>`, with one `<h1>`.
- Content rendered only after a LiveView connects is not in the Markdown.
  Render it in the first (static) render.

## Checks

- In tests: `Signpost.Test.assert_policy(MyAppWeb.Endpoint,
  MyAppWeb.AgentPolicy)`.
- In CI, without a server: `mix signpost.check --policy Module --static`.
- Live: `mix signpost.check --policy Module https://site`.
- To fix failures with an agent: add `--prompt`.
