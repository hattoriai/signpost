# Write /llms.txt for {{app}}

Write the site's `/llms.txt`: a short Markdown file that tells an AI agent
what the site is and which pages to read first. The format is at
https://llmstxt.org/.

If there is a draft (from `mix signpost.gen.llms_txt`), start from it.
Else read the router, the home page and the about page.

## The format

```markdown
# Site name

> One or two sentences: what this is, and for whom. Write it for someone
> who has never heard of it.

Optional paragraphs with facts an agent needs: who makes it, what it
costs, what it does not do.

## Section

- [Page title](https://example.com/page.md): what the page answers, in a few words

## Optional

- [Less important page](https://example.com/other.md): a note
```

## Rules

- One H1, then the `>` summary, then H2 sections of link lists.
- Link to the Markdown address of each page (`/about.md`, `/index.md` for
  `/`) when the policy serves it as Markdown, else to the page.
- Link only to pages that AI search bots may read under the policy (where
  `search` and `ai_input` are yes). Never link to an admin page, a page
  behind a login, or content the policy closes.
- Name things as the site names them. State facts; do not sell. No
  "revolutionary", "seamless" or "cutting-edge".
- Keep it short: 10 to 30 links. Put what matters first.
- Ask the owner to confirm the summary and the facts before you save.

Save it as `priv/llms.txt`, add `llms_txt {:priv, :{{app}}, "llms.txt"}`
to `{{policy_module}}`, then run
`mix signpost.check --policy {{policy_module}} --static`. It reports a link
to a closed page, and a file that does not follow the format.

The policy:

{{policy}}
