defmodule Signpost.Check.HTTP do
  @moduledoc """
  The fetch function of `Signpost.Check` over HTTP, with Erlang's `:httpc`:
  no dependency. HTTPS is verified against the operating system's
  certificates. Redirects are not followed, as the checks expect.
  """

  @timeout 15_000

  @doc "Fetches `url`. See `t:Signpost.Check.fetch/0`."
  @spec fetch(:get | :head, String.t(), [{String.t(), String.t()}]) ::
          {:ok, Signpost.Check.response()} | {:error, term()}
  def fetch(method, url, headers) do
    {:ok, _} = Application.ensure_all_started([:inets, :ssl])

    request =
      {String.to_charlist(url), [{~c"user-agent", ~c"signpost-check"} | charlists(headers)]}

    http_opts = [
      timeout: @timeout,
      connect_timeout: @timeout,
      autoredirect: false,
      ssl: ssl_opts()
    ]

    case :httpc.request(method, request, http_opts, body_format: :binary) do
      {:ok, {{_version, status, _reason}, response_headers, body}} ->
        {:ok, %{status: status, headers: strings(response_headers), body: body}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp ssl_opts do
    [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]
  end

  defp charlists(headers),
    do: for({k, v} <- headers, do: {String.to_charlist(k), String.to_charlist(v)})

  defp strings(headers), do: for({k, v} <- headers, do: {List.to_string(k), List.to_string(v)})
end
