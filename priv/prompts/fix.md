# Fix what Signpost's checks found

Signpost checked how AI agents read this site (the same rules as
https://agent-visibility-check.netlify.app/, held to the site's policy).
Fix what failed. Read `deps/signpost/usage-rules.md` first.

## What failed

{{results}}

## The policy

{{policy}}

## How to fix

- **robots** - serve robots.txt from the policy: `plug Signpost` does,
  unless `Plug.Static` serves a `priv/static/robots.txt` first (remove
  it). If the policy itself is wrong, do not change it: ask the owner.
- **server_html** - the content must be in the HTML the server sends,
  not added by JavaScript. For a LiveView, render it in the first
  (static) render, not after `connected?/1`.
- **semantics** - one `<main>` around the content, one `<h1>` on the page.
- **read_budget** - the page is too long for an agent. Move parts to
  their own pages, or mark parts with `data-signpost="skip"`.
- **markdown_url**, **negotiation**, **link_tag**, **link_header** - the
  plug is missing, comes after the router, or the policy does not set
  `markdown: true` for this path.
- **content_signal** - comes from the policy's `defaults`; serve
  robots.txt from the policy.
- **llms_txt** - `mix signpost.prompt llms_txt`.

Change as little as you can. Do not change the policy's choices (search,
AI answers, AI training) without asking the owner. Then run the tests and
`mix signpost.check` again.
