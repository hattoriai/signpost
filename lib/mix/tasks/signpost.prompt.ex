defmodule Mix.Tasks.Signpost.Prompt do
  @shortdoc "Prints a prompt for your coding agent, filled in with your site"

  @moduledoc """
  Prints one of Signpost's prompts for a coding agent (Claude Code, Codex,
  Cursor and others), filled in with your app and policy, ready to paste.
  These cover the work Signpost cannot do alone: decisions that are the
  site owner's, and words only someone who knows the site can write.

      $ mix signpost.prompt setup --copy
      $ mix signpost.prompt policy
      $ mix signpost.prompt llms_txt --policy MyAppWeb.AgentPolicy --copy

  The prompts:

    * `setup` - add Signpost to this Phoenix app: the policy questions,
      the plug, robots.txt, llms.txt and a test.
    * `policy` - the questions to ask the site's owner, and how to write
      the answers as a `Signpost.Policy`.
    * `llms_txt` - write `/llms.txt`.
    * `fix` - fix what the checks found. `mix signpost.check --prompt`
      fills it in with the failures.

  ## Options

    * `--policy Module` - add the policy, as a table, to the prompt.
    * `--copy` - copy the prompt to the clipboard (`pbcopy`, `wl-copy`,
      `xclip` or `clip.exe`) too.
  """

  use Mix.Task

  alias Signpost.Prompts

  @impl Mix.Task
  def run(argv) do
    {opts, args} = OptionParser.parse!(argv, strict: [policy: :string, copy: :boolean])

    name =
      case args do
        [name] when is_binary(name) ->
          if name in Prompts.names(),
            do: name,
            else:
              Mix.raise("Unknown prompt #{name}. Prompts: #{Enum.join(Prompts.names(), ", ")}")

        _other ->
          Mix.raise("Name a prompt: mix signpost.prompt #{Enum.join(Prompts.names(), "|")}")
      end

    text = Prompts.render(name, assigns(opts))
    Mix.shell().info(text)
    if opts[:copy], do: copy_or_say(text)
  end

  @doc false
  def copy_or_say(text) do
    case Prompts.copy(text) do
      :ok ->
        Mix.shell().info([:green, "\nCopied. Paste it into your coding agent.", :reset])

      {:error, :no_clipboard} ->
        Mix.shell().info("\nNo clipboard tool found: copy the text above.")
    end
  end

  defp assigns(opts) do
    project = Mix.Project.config()

    policy =
      case opts[:policy] do
        nil ->
          "No policy module yet."

        name ->
          if Mix.Project.get(), do: Mix.Task.run("compile")
          Prompts.describe_policy(Signpost.Policy.fetch(Module.safe_concat([name])))
      end

    %{
      app: to_string(project[:app] || "this app"),
      app_web: web_module(project),
      policy: policy,
      policy_module: opts[:policy] || "#{web_module(project)}.AgentPolicy",
      results: "Run `mix signpost.check --prompt` to fill this in."
    }
  end

  defp web_module(project) do
    case project[:app] do
      nil -> "MyAppWeb"
      app -> Macro.camelize(to_string(app)) <> "Web"
    end
  end
end
