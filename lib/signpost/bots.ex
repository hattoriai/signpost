defmodule Signpost.Bots do
  @moduledoc """
  The AI crawlers and fetchers, by the user-agent token each maker
  documents, in three groups:

    * `training/0` - collect pages to train models.
    * `search/0` - index pages for an AI search, and answer from them.
    * `user/0` - fetch a page when a person asks an assistant about it.
      Their makers say they may not follow robots.txt, because a person
      asked for the page.

  `checked/0` lists the bots that agent-visibility checks read robots.txt
  for. A rule that blocks one of them on a page fails that check.

  `training_token/0` is not a crawler. It is the training-preference token
  of the IETF draft draft-kelley-aipref-training-preference-signal: a group
  that names it asks every crawler not to train on what it disallows.
  `User-agent: *` does not count. Anthropic follows it, and Google, OpenAI
  and Microsoft have said they will.

  Sources: each maker's crawler documentation (OpenAI, Anthropic, Google,
  Perplexity, Apple, Meta, Common Crawl, Amazon), read in December 2026.
  """

  @training ~w(
    GPTBot ClaudeBot anthropic-ai claude-web Google-Extended Applebot-Extended
    meta-externalagent FacebookBot CCBot Amazonbot Bytespider cohere-ai
    cohere-training-data-crawler Diffbot AI2Bot ImagesiftBot Omgilibot
  )

  @search ~w(OAI-SearchBot Claude-SearchBot PerplexityBot Amzn-SearchBot meta-webindexer)

  @user ~w(ChatGPT-User Claude-User Perplexity-User Amzn-User meta-externalfetcher)

  @checked ~w(
    GPTBot OAI-SearchBot ChatGPT-User ClaudeBot Claude-SearchBot Claude-User
    PerplexityBot Perplexity-User Google-Extended
  )

  @doc "Crawlers that collect pages to train models."
  @spec training() :: [String.t()]
  def training, do: @training

  @doc "Crawlers that index pages for an AI search, and answer from them."
  @spec search() :: [String.t()]
  def search, do: @search

  @doc "Fetchers that read a page when a person asks an assistant about it."
  @spec user() :: [String.t()]
  def user, do: @user

  @doc "The bots that agent-visibility checks expect to be allowed."
  @spec checked() :: [String.t()]
  def checked, do: @checked

  @doc "The training-preference token: `__usage_ai-training`."
  @spec training_token() :: String.t()
  def training_token, do: "__usage_ai-training"
end
