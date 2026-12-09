# Make {{app}} readable by AI agents, with Signpost

Add the Elixir library Signpost to this Phoenix app, so that AI agents can
read the pages the owner chooses, and only those, as the owner chooses.
Read `deps/signpost/usage-rules.md` first, and the docs of `Signpost` and
`Signpost.Policy`.

Do the steps in order. Stop and ask the owner where a step says so.

1. **Add the dependency**: `{:signpost, "~> 0.1"}` in `mix.exs`, then
   `mix deps.get`.

2. **The policy (ask the owner).** Follow
   `mix signpost.prompt policy`: ask the owner the questions it gives,
   and write `{{policy_module}}` from the answers. Do not choose search,
   AI answer or AI training settings for the owner.

3. **The plug.** In the endpoint, after `Plug.Head` (or the session
   plugs) and before the router:

   ```elixir
   plug Signpost, policy: {{policy_module}}
   ```

   Remove `priv/static/robots.txt`, and remove `robots.txt` from the
   endpoint's `Plug.Static` `only:` list (or from `static_paths/0`), so
   that Signpost serves it. If `Plug.Static` comes first, it serves the
   old file.

4. **The page.** Signpost turns the page's `<main>` (else `<article>`,
   else `<body>`) into Markdown. Check the root layout: the content
   should be in one `<main>`, with one `<h1>` on each page. Add
   `data-signpost="skip"` to parts an agent does not need (cookie banners,
   newsletter forms). Do not change how a page looks.

5. **llms.txt (ask the owner).** Draft it with
   `mix signpost.gen.llms_txt http://localhost:4000 / /about ...`, then
   follow `mix signpost.prompt llms_txt`. Save it as `priv/llms.txt` and
   add `llms_txt {:priv, :{{app}}, "llms.txt"}` to the policy.

6. **A test.** Add to the endpoint's or a controller's tests:

   ```elixir
   test "agents can read the site as the policy says" do
     Signpost.Test.assert_policy({{app_web}}.Endpoint, {{policy_module}})
   end
   ```

   Run it and fix what fails. Add
   `mix signpost.check --policy {{policy_module}} --static` to CI.

7. **Check the live site** after the deploy:
   `mix signpost.check --policy {{policy_module}} https://your-site`, or
   paste the address into https://agent-visibility-check.netlify.app/.
   On a page where the policy blocks a bot on purpose, that page reports
   the robots rule as failed: that is the policy working.

Tell the owner, at the end, what agents can now read, what they cannot,
and what is left to do.
