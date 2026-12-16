defmodule Signpost.Check.HTTPTest do
  # Over real HTTP, on both web servers Phoenix runs on, with compression on
  # and off: each server writes Vary its own way.
  use ExUnit.Case, async: false

  alias Signpost.Check

  @servers [
    {"Bandit", :bandit, []},
    {"Bandit, no compression", :bandit, [http_options: [compress: false]]},
    {"Cowboy, compressing", :cowboy, [compress: true]},
    {"Cowboy", :cowboy, []}
  ]

  for {name, server, options} <- @servers do
    describe name do
      setup do
        %{base: start_server(unquote(server), unquote(options))}
      end

      test "the headers arrive whole, Vary on one line", %{base: base} do
        for accept <- ["text/markdown", "text/html, text/markdown;q=0.5"] do
          {:ok, response} =
            Check.HTTP.fetch(:get, base <> "/about", [
              {"accept", accept},
              {"accept-encoding", "gzip"}
            ])

          assert response.status == 200

          assert for({"vary", value} <- response.headers, do: value) == [
                   "Accept, Accept-Encoding"
                 ]
        end
      end

      test "X-Robots-Tag arrives with every crawler's directives first", %{base: base} do
        {:ok, response} = Check.HTTP.fetch(:get, base <> "/drafts/one", [{"accept", "text/html"}])
        values = for {"x-robots-tag", value} <- response.headers, do: value

        # Bandit sends each line; Cowboy joins them into one.
        assert Enum.join(values, ", ") == "noindex, noimageindex, googlebot: max-snippet:0"

        results =
          Check.run(base <> "/drafts/one",
            fetch: &Check.HTTP.fetch/3,
            policy: Signpost.TestPolicy
          )

        assert Check.passed?(results), inspect(Enum.reject(results, &(&1.status == :pass)))
      end

      test "every check passes, held to the policy", %{base: base} do
        results =
          Check.run(base <> "/about", fetch: &Check.HTTP.fetch/3, policy: Signpost.TestPolicy)

        assert Check.passed?(results), inspect(Enum.reject(results, &(&1.status == :pass)))
      end
    end
  end

  test "the mix task prints the results and fails on a failed rule" do
    base = start_server(:bandit, [])
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)

    assert Mix.Tasks.Signpost.Check.run([base <> "/about", "--policy", "Signpost.TestPolicy"]) in [
             :ok,
             nil
           ]

    assert_received {:mix_shell, :info, [_ | _]}

    assert catch_exit(Mix.Tasks.Signpost.Check.run([base <> "/about"])) == {:shutdown, 1}
  end

  test "the mix task checks the policy's pages, or the patterns given, and prompts a fix" do
    base = start_server(:bandit, [])
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)

    Mix.Tasks.Signpost.Check.run(["--policy", "Signpost.TestPolicy", base, "/docs/*"])
    headings = for {:mix_shell, :info, ["\nhttp" <> _ = line]} <- flush(), do: line
    assert [start, private] = headings
    assert start == "\n#{base}/docs/start  11/11\n"
    # Not served as Markdown: only the site's rules apply.
    assert private == "\n#{base}/docs/private  4/4\n"

    assert catch_exit(
             Mix.Tasks.Signpost.Check.run([base <> "/contact", "--only", "link_tag", "--prompt"])
           ) == {:shutdown, 1}

    messages = for {:mix_shell, :info, message} <- flush(), do: IO.iodata_to_binary(message)
    assert Enum.any?(messages, &(&1 =~ "# Fix what Signpost's checks found"))
  end

  defp flush do
    receive do
      message -> [message | flush()]
    after
      0 -> []
    end
  end

  defp start_server(:bandit, options) do
    server =
      start_supervised!(
        {Bandit,
         [plug: Signpost.TestSite, port: 0, ip: :loopback, startup_log: false] ++ options},
        id: make_ref()
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    "http://127.0.0.1:#{port}"
  end

  defp start_server(:cowboy, options) do
    ref = make_ref()

    spec =
      Plug.Cowboy.child_spec(
        scheme: :http,
        plug: Signpost.TestSite,
        options: [port: 0, ip: {127, 0, 0, 1}, ref: ref] ++ options
      )

    start_supervised!(Map.put(spec, :id, ref))
    "http://127.0.0.1:#{:ranch.get_port(ref)}"
  end
end
