defmodule Signpost.LiveViewTest do
  # LiveView pages behind Signpost, through a real Phoenix endpoint. An
  # agent gets the first render, the one sent before the page connects.
  use ExUnit.Case, async: false

  alias Signpost.LiveSite.Endpoint

  setup_all do
    Application.put_env(:phoenix, :json_library, JSON)

    Application.put_env(:signpost, Endpoint,
      url: [host: "www.example.com"],
      secret_key_base: String.duplicate("signpost", 8),
      live_view: [signing_salt: "signpost-live"],
      render_errors: [formats: [html: Signpost.LiveSite.Layouts]],
      server: false
    )

    start_supervised!(Endpoint)
    :ok
  end

  defp get(path, accept) do
    {:ok, response} =
      Signpost.Test.fetch(Endpoint).(:get, "http://www.example.com" <> path, [{"accept", accept}])

    response
  end

  test "the first render of a LiveView is served as Markdown" do
    for response <- [get("/live/guide.md", "*/*"), get("/live/guide", "text/markdown")] do
      assert response.status == 200
      assert {"content-type", "text/markdown; charset=utf-8"} in response.headers

      assert response.body =~ "# The guide"
      assert response.body =~ "1. Add the dependency\n2. Write the policy\n3. Add the plug"
      refute response.body =~ "Shown after a click"
      refute response.body =~ "Home"
      refute response.body =~ "phx-"
    end
  end

  test "the HTML of a LiveView gets the alternate link, in its head and as a header" do
    response = get("/live/guide", "text/html")

    assert response.status == 200
    assert response.body =~ ~s(data-phx-main)

    assert response.body =~
             ~s(<link rel="alternate" type="text/markdown" href="http://www.example.com/live/guide.md">)

    assert {"link",
            ~s(<http://www.example.com/live/guide.md>; rel="alternate"; type="text/markdown")} in response.headers
  end

  test "content that waits for the connection is not in the Markdown" do
    markdown = get("/live/async.md", "*/*").body

    assert markdown =~ "Loading the report."
    refute markdown =~ "Loaded with assign_async."
    refute markdown =~ "Loaded when connected."
  end

  test "every check passes on a LiveView page, held to the policy" do
    Signpost.Test.assert_policy(Endpoint, Signpost.LiveSite.Policy,
      skip: [:llms_txt],
      sitemap: false
    )
  end
end
