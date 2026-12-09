defmodule Signpost.Check.HTTPTest do
  use ExUnit.Case, async: true

  alias Signpost.Check

  setup do
    server =
      start_supervised!(
        {Bandit, plug: Signpost.TestSite, port: 0, ip: :loopback, startup_log: false}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    %{base: "http://127.0.0.1:#{port}"}
  end

  test "fetches over HTTP, with the headers asked for", %{base: base} do
    assert {:ok, %{status: 200, headers: headers, body: body}} =
             Check.HTTP.fetch(:get, base <> "/about", [{"accept", "text/markdown"}])

    assert {"content-type", "text/markdown; charset=utf-8"} in headers
    assert body =~ "# About us"
  end

  test "runs every check over HTTP", %{base: base} do
    results = Check.run(base <> "/about", fetch: &Check.HTTP.fetch/3, skip: [:robots])
    assert Check.passed?(results), inspect(Enum.reject(results, &(&1.status == :pass)))
  end

  test "the mix task prints the results and fails on a failed rule", %{base: base} do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)

    assert Mix.Tasks.Signpost.Check.run([base <> "/", "--skip", "robots"]) in [:ok, nil]
    assert_received {:mix_shell, :info, [_ | _]}

    assert catch_exit(Mix.Tasks.Signpost.Check.run([base <> "/"])) == {:shutdown, 1}
  end
end
