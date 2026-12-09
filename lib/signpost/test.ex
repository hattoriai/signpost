defmodule Signpost.Test do
  @moduledoc """
  The agent visibility checks in your tests, through your endpoint, with no
  server and no network: the way `Phoenix.ConnTest` calls it.

  One test covers the whole policy:

      test "agents can read what the policy says they can" do
        Signpost.Test.assert_policy(MyAppWeb.Endpoint, MyAppWeb.AgentPolicy)
      end

  It fails on the policy's own problems (`Signpost.Policy.lint/1`), then
  checks every page the policy names: each exact path, the `examples:` of
  each `*` pattern, and paths the sitemap lists under a `*` pattern (up to
  `:per_pattern`, 3 by default). Each page is held to the policy's rules
  for its path (`Signpost.Check`).

  Or one page at a time:

      Signpost.Test.assert_agent_readable(MyAppWeb.Endpoint, "/pricing",
        policy: MyAppWeb.AgentPolicy
      )

  The pages render as in any controller test: with your test database and
  whatever data the test sets up.
  """

  import ExUnit.Assertions

  alias Signpost.Check
  alias Signpost.Policy

  @doc """
  Runs `Signpost.Check` on `path` through `plug` (an endpoint, or any plug
  module, called with `init([])`). `opts`: `:policy`, `:only`, `:skip`,
  and `:host` (default `"www.example.com"`, as Phoenix's tests use).
  """
  @spec check(module(), String.t(), keyword()) :: [Check.Result.t()]
  def check(plug, path, opts \\ []) do
    {host, opts} = Keyword.pop(opts, :host, "www.example.com")
    Check.run("http://#{host}#{path}", Keyword.put(opts, :fetch, fetch(plug)))
  end

  @doc "Asserts that every rule passes on `path`. Takes the options of `check/3`."
  @spec assert_agent_readable(module(), String.t(), keyword()) :: [Check.Result.t()]
  def assert_agent_readable(plug, path, opts \\ []) do
    results = check(plug, path, opts)
    failed = Enum.filter(results, &(&1.status == :fail))

    assert failed == [],
           "#{path} is not readable by agents as it should be:\n" <> describe(failed)

    results
  end

  @doc """
  Asserts the policy holds on every page it names. `opts`: `:skip` and
  `:only` (rules), `:paths` (more paths to check), `:sitemap` (`false` to
  not read it), `:per_pattern` and `:host`.

  Returns the results by path.
  """
  @spec assert_policy(module(), module() | Policy.t(), keyword()) :: %{
          String.t() => [Check.Result.t()]
        }
  def assert_policy(plug, policy, opts \\ []) do
    policy = Policy.fetch(policy)
    errors = for {:error, message} <- Policy.lint(policy), do: message
    assert errors == [], "the policy has problems:\n" <> Enum.map_join(errors, "\n", &"  #{&1}")

    paths = pages(plug, policy, opts)
    assert paths != [], "the policy names no page to check: give its * patterns examples:"

    check_opts = opts |> Keyword.take([:skip, :only, :host]) |> Keyword.put(:policy, policy)
    results = Map.new(paths, &{&1, check(plug, &1, check_opts)})

    failed =
      for {path, path_results} <- results,
          result <- path_results,
          result.status == :fail,
          do: {path, result}

    assert failed == [],
           "agents cannot read the site as the policy says:\n" <>
             Enum.map_join(failed, "\n", fn {path, result} ->
               "#{path}\n" <> describe([result])
             end)

    results
  end

  @doc """
  The pages `assert_policy/3` checks: the policy's paths, the paths of
  `:paths`, and up to `:per_pattern` paths from the sitemap under each `*`
  pattern.
  """
  @spec pages(module(), Policy.t(), keyword()) :: [String.t()]
  def pages(plug, %Policy{} = policy, opts \\ []) do
    from_sitemap =
      if Keyword.get(opts, :sitemap, true), do: sitemap_paths(plug, policy, opts), else: []

    Enum.uniq(Policy.paths(policy) ++ Keyword.get(opts, :paths, []) ++ from_sitemap)
  end

  defp sitemap_paths(plug, policy, opts) do
    per_pattern = Keyword.get(opts, :per_pattern, 3)
    host = Keyword.get(opts, :host, "www.example.com")

    patterns =
      for %{pattern: pattern} <- policy.rules,
          String.ends_with?(pattern, "*") or String.contains?(pattern, "/:"),
          do: pattern

    case fetch(plug).(:get, "http://#{host}/sitemap.xml", []) do
      {:ok, %{status: 200, body: body}} ->
        locs =
          Regex.scan(~r{<loc>\s*([^<\s]+)\s*</loc>}, body, capture: :all_but_first)
          |> List.flatten()

        paths = Enum.map(locs, &(URI.parse(&1).path || "/"))

        Enum.flat_map(patterns, fn pattern ->
          paths |> Enum.filter(&Signpost.Paths.matches?(&1, [pattern])) |> Enum.take(per_pattern)
        end)

      _other ->
        []
    end
  end

  defp describe(results) do
    Enum.map_join(results, "\n", &"  #{&1.rule}: #{&1.detail}\n    fix: #{&1.fix}")
  end

  @doc "A `Signpost.Check` fetch function that calls `plug` in this process."
  @spec fetch(module()) :: Check.fetch()
  def fetch(plug) do
    fn method, url, headers ->
      uri = URI.parse(url)
      path = uri.path <> if(uri.query, do: "?" <> uri.query, else: "")

      conn =
        Plug.Test.conn(method, path)
        |> Map.merge(%{host: uri.host, scheme: scheme(uri.scheme), port: uri.port})
        |> put_req_headers(headers)
        |> plug.call(plug.init([]))

      {:ok,
       %{
         status: conn.status,
         headers: conn.resp_headers,
         body: IO.iodata_to_binary(conn.resp_body || "")
       }}
    end
  end

  defp put_req_headers(conn, headers),
    do: Enum.reduce(headers, conn, fn {k, v}, conn -> Plug.Conn.put_req_header(conn, k, v) end)

  defp scheme("https"), do: :https
  defp scheme(_http), do: :http
end
