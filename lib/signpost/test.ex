defmodule Signpost.Test do
  @moduledoc """
  The agent visibility checks in your tests, through your endpoint, with no
  server and no network.

      test "the pricing page is readable by agents" do
        Signpost.Test.assert_agent_readable(MyAppWeb.Endpoint, "/pricing")
      end

  A rule you fail by choice, such as `:robots` on a site that blocks AI
  training, is skipped with `skip: [:robots]`.
  """

  import ExUnit.Assertions

  alias Signpost.Check

  @doc """
  Runs `Signpost.Check` on `path` through `plug` (an endpoint, or any plug
  module, called with `init([])`). `opts`: `:only`, `:skip`, and `:host`
  (default `"www.example.com"`, as Phoenix's tests use).
  """
  @spec check(module(), String.t(), keyword()) :: [Check.Result.t()]
  def check(plug, path, opts \\ []) do
    host = Keyword.get(opts, :host, "www.example.com")

    Check.run(
      "http://#{host}#{path}",
      Keyword.put(opts, :fetch, fetch(plug)) |> Keyword.delete(:host)
    )
  end

  @doc "Asserts that every rule passes on `path`. Takes the options of `check/3`."
  @spec assert_agent_readable(module(), String.t(), keyword()) :: [Check.Result.t()]
  def assert_agent_readable(plug, path, opts \\ []) do
    results = check(plug, path, opts)
    failed = Enum.filter(results, &(&1.status == :fail))

    assert failed == [],
           "#{path} is not readable by agents:\n" <>
             Enum.map_join(failed, "\n", &"  #{&1.rule}: #{&1.detail}\n    fix: #{&1.fix}")

    results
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
        |> then(fn conn ->
          Enum.reduce(headers, conn, fn {k, v}, conn -> Plug.Conn.put_req_header(conn, k, v) end)
        end)
        |> plug.call(plug.init([]))

      {:ok,
       %{
         status: conn.status,
         headers: conn.resp_headers,
         body: IO.iodata_to_binary(conn.resp_body || "")
       }}
    end
  end

  defp scheme("https"), do: :https
  defp scheme(_http), do: :http
end
