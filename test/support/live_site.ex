defmodule Signpost.LiveSite do
  @moduledoc false
  # A Phoenix app with LiveView pages, as `mix phx.new` makes one, with
  # Signpost in its endpoint.

  defmodule Policy do
    @moduledoc false
    use Signpost.Policy

    defaults search: true, ai_input: true, ai_train: false

    path "/live/*", markdown: true, examples: ["/live/guide", "/live/async"]
  end

  defmodule Layouts do
    @moduledoc false
    use Phoenix.Component

    def root(assigns) do
      ~H"""
      <!DOCTYPE html>
      <html lang="en">
        <head>
          <meta charset="utf-8" />
          <title>{assigns[:page_title]}</title>
          <script defer src="/assets/app.js"></script>
        </head>
        <body>
          <nav><a href="/">Home</a></nav>
          {@inner_content}
        </body>
      </html>
      """
    end
  end

  defmodule GuideLive do
    @moduledoc false
    # Content loaded in mount/3: in the first render.
    use Phoenix.LiveView

    def mount(_params, _session, socket) do
      steps = ["Add the dependency", "Write the policy", "Add the plug"]
      {:ok, assign(socket, page_title: "Guide", steps: steps, open?: false)}
    end

    def handle_event("open", _params, socket), do: {:noreply, assign(socket, open?: true)}

    def render(assigns) do
      ~H"""
      <main>
        <h1>The guide</h1>
        <p>{String.duplicate("Signpost shows agents the way through a site. ", 6)}</p>
        <ol>
          <li :for={step <- @steps}>{step}</li>
        </ol>
        <button phx-click="open">Show more</button>
        <p :if={@open?}>Shown after a click.</p>
      </main>
      """
    end
  end

  defmodule AsyncLive do
    @moduledoc false
    # Content loaded only when connected: not in the first render.
    use Phoenix.LiveView

    def mount(_params, _session, socket) do
      socket =
        socket
        |> assign(page_title: "Async", stats: nil)
        |> assign_async(:report, fn -> {:ok, %{report: "Loaded with assign_async."}} end)

      socket =
        if connected?(socket), do: assign(socket, stats: "Loaded when connected."), else: socket

      {:ok, socket}
    end

    def render(assigns) do
      ~H"""
      <main>
        <h1>Async</h1>
        <p>{String.duplicate("Signpost shows agents the way through a site. ", 6)}</p>
        <.async_result :let={report} assign={@report}>
          <:loading>Loading the report.</:loading>
          <p>{report}</p>
        </.async_result>
        <p :if={@stats}>{@stats}</p>
      </main>
      """
    end
  end

  defmodule Router do
    @moduledoc false
    use Phoenix.Router
    import Phoenix.LiveView.Router

    pipeline :browser do
      plug :accepts, ["html"]
      plug :fetch_session
      plug :put_root_layout, html: {Layouts, :root}
      plug :protect_from_forgery
    end

    scope "/live" do
      pipe_through(:browser)
      live("/guide", GuideLive)
      live("/async", AsyncLive)
    end
  end

  defmodule Endpoint do
    @moduledoc false
    use Phoenix.Endpoint, otp_app: :signpost

    @session_options [store: :cookie, key: "_live_site", signing_salt: "signpost"]

    socket("/live", Phoenix.LiveView.Socket,
      websocket: [connect_info: [session: @session_options]]
    )

    plug Plug.Head
    plug Plug.Session, @session_options
    plug Signpost, policy: Policy
    plug Router
  end
end
