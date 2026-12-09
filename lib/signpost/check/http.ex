defmodule Signpost.Check.HTTP do
  @moduledoc """
  The fetch function of `Signpost.Check` over HTTP, with Mint. It keeps
  every header line as the server sent it: Bandit, for one, sends a second
  `vary` line when it compresses, and a client that keeps only one of them
  would report `Vary: Accept` missing. HTTPS is verified against the
  operating system's certificates. Redirects are not followed, as the
  checks expect.
  """

  @timeout 15_000

  @doc "Fetches `url`. See `t:Signpost.Check.fetch/0`."
  @spec fetch(:get | :head, String.t(), [{String.t(), String.t()}]) ::
          {:ok, Signpost.Check.response()} | {:error, term()}
  def fetch(method, url, headers) do
    uri = URI.parse(url)
    scheme = if uri.scheme == "https", do: :https, else: :http
    path = (uri.path || "/") <> if(uri.query, do: "?" <> uri.query, else: "")
    headers = [{"user-agent", "signpost-check"} | headers]
    verb = method |> Atom.to_string() |> String.upcase()

    with {:ok, conn} <- Mint.HTTP.connect(scheme, uri.host, uri.port, connect_opts(scheme)),
         {:ok, conn, ref} <- Mint.HTTP.request(conn, verb, path, headers, nil) do
      result = receive_response(conn, ref, %{status: nil, headers: [], body: []})
      result
    end
  end

  defp connect_opts(:https),
    do: [mode: :passive, timeout: @timeout, transport_opts: [cacerts: :public_key.cacerts_get()]]

  defp connect_opts(:http), do: [mode: :passive, timeout: @timeout]

  defp receive_response(conn, ref, acc) do
    case Mint.HTTP.recv(conn, 0, @timeout) do
      {:ok, conn, responses} ->
        case Enum.reduce(responses, {:cont, acc}, &collect(&1, &2, ref)) do
          {:done, acc} ->
            Mint.HTTP.close(conn)

            {:ok,
             %{status: acc.status, headers: acc.headers, body: IO.iodata_to_binary(acc.body)}}

          {:cont, acc} ->
            receive_response(conn, ref, acc)
        end

      {:error, conn, reason, _responses} ->
        Mint.HTTP.close(conn)
        {:error, reason}
    end
  end

  defp collect(_response, {:done, acc}, _ref), do: {:done, acc}
  defp collect({:status, ref, status}, {:cont, acc}, ref), do: {:cont, %{acc | status: status}}

  defp collect({:headers, ref, headers}, {:cont, acc}, ref),
    do: {:cont, %{acc | headers: acc.headers ++ headers}}

  defp collect({:data, ref, data}, {:cont, acc}, ref),
    do: {:cont, %{acc | body: [acc.body | data]}}

  defp collect({:done, ref}, {:cont, acc}, ref), do: {:done, acc}
  defp collect(_other, state, _ref), do: state
end
