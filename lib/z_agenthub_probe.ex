defmodule ZAgentHub.Probe do
  @moduledoc "Interoperability probe for LingoFuse-elixirAgent."

  alias ZAgentHub.{ChatOptions, Client, Error, Options}

  def main(args \\ []) do
    case parse_args(args) do
      {:ok, %{help: true}} ->
        usage()
        :ok

      {:ok, opts} ->
        case run(opts) do
          {:ok, result} ->
            IO.puts(LingoFuse.LfIo.encode_json(result))

          {:error, %Error{} = err} ->
            IO.puts(:stderr, "[elixir-agent probe] ERROR: " <> Exception.message(err))
            System.halt(1)
        end

      {:error, message} ->
        IO.puts(:stderr, "[elixir-agent probe] " <> message)
        usage()
        System.halt(2)
    end
  end

  defp usage do
    IO.puts(:stderr, "Usage: z_agenthub_probe [--endpoint ADDR] [--app APP] [--token TOKEN]")
    IO.puts(:stderr, "  [--timeout MS] [--session ID] [--title TEXT] [--keep-session]")
    IO.puts(:stderr, "  [--chat MESSAGE] [--delete-session]")
  end

  defp default_options do
    %{
      endpoint: System.get_env("Z_AGENTHUB_ENDPOINT") |> blank_default("ipc:z_agenthub"),
      app: System.get_env("Z_AGENTHUB_APP") |> blank_default("ZAgentHub"),
      token: System.get_env("Z_AGENTHUB_TOKEN") |> blank_default(""),
      timeout: 10_000,
      session: System.get_env("Z_AGENTHUB_SESSION") |> blank_default(""),
      title: "elixir-agent probe",
      keep_session: false,
      delete_session: false,
      chat: "",
      help: false
    }
  end

  defp blank_default(nil, fallback), do: fallback

  defp blank_default(value, fallback) do
    trimmed = String.trim(value)
    if trimmed == "", do: fallback, else: trimmed
  end

  defp parse_args(args), do: parse_args(args, default_options())

  defp parse_args([], acc), do: {:ok, acc}
  defp parse_args(["--help" | _], acc), do: {:ok, %{acc | help: true}}
  defp parse_args(["-h" | _], acc), do: {:ok, %{acc | help: true}}
  defp parse_args(["--keep-session" | rest], acc), do: parse_args(rest, %{acc | keep_session: true})
  defp parse_args(["--delete-session" | rest], acc), do: parse_args(rest, %{acc | delete_session: true})

  defp parse_args([arg | rest], acc) do
    if String.starts_with?(arg, "--") do
      case String.split(String.trim_leading(arg, "--"), "=", parts: 2) do
        [key, value] ->
          with {:ok, acc} <- set_option(key, value, acc), do: parse_args(rest, acc)

        [key] ->
          case rest do
            [value | tail] ->
              with {:ok, acc} <- set_option(key, value, acc), do: parse_args(tail, acc)

            [] ->
              {:error, "missing value for --" <> key}
          end
      end
    else
      {:error, "unexpected argument: " <> arg}
    end
  end

  defp set_option("endpoint", value, acc), do: {:ok, %{acc | endpoint: value}}
  defp set_option("app", value, acc), do: {:ok, %{acc | app: value}}
  defp set_option("token", value, acc), do: {:ok, %{acc | token: value}}
  defp set_option("session", value, acc), do: {:ok, %{acc | session: value}}
  defp set_option("title", value, acc), do: {:ok, %{acc | title: value}}
  defp set_option("chat", value, acc), do: {:ok, %{acc | chat: value}}

  defp set_option("timeout", value, acc) do
    case Integer.parse(value) do
      {number, ""} -> {:ok, %{acc | timeout: number}}
      _ -> {:error, "invalid timeout: " <> value}
    end
  end

  defp set_option(key, _value, _acc), do: {:error, "unknown option --" <> key}

  defp run(opts) do
    timeout = if opts.timeout > 0, do: opts.timeout, else: 10_000

    client =
      Client.new(%Options{
        endpoint: opts.endpoint,
        app_name: opts.app,
        timeout_ms: timeout,
        token: opts.token
      })

    try do
      with :ok <- Client.connect(client),
           {:ok, info} <- Client.service_info(client),
           {:ok, health} <- Client.health(client),
           {:ok, manifest} <- Client.manifest(client),
           {:ok, tools} <- Client.tools(client),
           {:ok, session_id, created_here} <- ensure_session(client, opts),
           {:ok, session} <- Client.get_session(client, session_id),
           {:ok, listed} <- Client.list_sessions(client, 100) do
        list_contains = Enum.any?(listed.sessions, fn item -> item.id == session_id end)

        result = %{
          "language" => "elixir",
          "client" => "LingoFuse-elixirAgent",
          "endpoint" => opts.endpoint,
          "app" => opts.app,
          "service" => string_field(info, "name"),
          "version" => string_field(info, "version"),
          "app_name" => string_field(info, "app_name"),
          "apis_count" => array_len(Map.get(info, "apis")),
          "health_ok" => health["ok"] == true,
          "manifest_kind" => string_field(manifest, "kind"),
          "tools_count" => array_len(Map.get(tools, "tools")),
          "session_id" => session.id,
          "session_title" => session.title,
          "session_ok" => session.id == session_id,
          "list_count" => listed.count,
          "list_contains_session" => list_contains,
          "roundtrip" => true
        }

        with {:ok, result} <- maybe_chat(result, client, session_id, opts.chat),
             {:ok, result} <- maybe_delete(result, client, session_id, created_here, opts) do
          {:ok, result}
        end
      end
    after
      Client.close(client)
    end
  end

  defp ensure_session(client, opts) do
    case String.trim(opts.session) do
      "" ->
        with {:ok, session} <- Client.create_session(client, opts.title, "default") do
          {:ok, session.id, true}
        end

      session_id ->
        {:ok, session_id, false}
    end
  end

  defp maybe_chat(result, client, session_id, chat) do
    if String.trim(chat) == "" do
      {:ok, result}
    else
      case Client.chat(client, chat, %ChatOptions{session_id: session_id, wait: true}) do
        {:ok, chat_result} ->
          {:ok,
           result
           |> Map.put("chat_ok", true)
           |> Map.put("chat_task_id", chat_result.task_id)
           |> Map.put("chat_answer", chat_result.answer)}

        {:error, %Error{} = err} ->
          {:ok,
           result
           |> Map.put("chat_ok", false)
           |> Map.put("chat_error", Exception.message(err))}
      end
    end
  end

  defp maybe_delete(result, client, session_id, created_here, opts) do
    should_delete = (created_here and not opts.keep_session) or opts.delete_session

    if should_delete do
      with :ok <- Client.delete_session(client, session_id) do
        {:ok, Map.put(result, "session_deleted", true)}
      end
    else
      {:ok, result}
    end
  end

  defp string_field(map, key) when is_map(map) do
    case Map.get(map, key) do
      value when is_binary(value) -> value
      _ -> ""
    end
  end

  defp array_len(value) when is_list(value), do: length(value)
  defp array_len(_), do: 0
end