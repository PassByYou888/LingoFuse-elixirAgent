defmodule ZAgentHub.Options do
  @moduledoc "Client options for Z-AgentHub."

  defstruct endpoint: "ipc:z_agenthub",
            app_name: "ZAgentHub",
            timeout_ms: 10_000,
            token: ""

  @type t :: %__MODULE__{
          endpoint: String.t(),
          app_name: String.t(),
          timeout_ms: pos_integer(),
          token: String.t()
        }

  def default, do: %__MODULE__{}

  def normalize(%__MODULE__{} = opts) do
    %__MODULE__{
      endpoint: normalize_string(opts.endpoint, "ipc:z_agenthub"),
      app_name: normalize_string(opts.app_name, "ZAgentHub"),
      timeout_ms: normalize_timeout(opts.timeout_ms),
      token: normalize_string(opts.token, "")
    }
  end

  defp normalize_string(nil, fallback), do: fallback

  defp normalize_string(value, fallback) do
    value = value |> to_string() |> String.trim()
    if value == "", do: fallback, else: value
  end

  defp normalize_timeout(value) when is_integer(value) and value > 0, do: value
  defp normalize_timeout(_), do: 10_000
end

defmodule ZAgentHub.Error do
  @moduledoc "Protocol, transport and service error for Z-AgentHub clients."
  defexception [:api, :code, :status, :detail, :payload]

  def new(api, code, detail, status \\ 0, payload \\ nil) do
    %__MODULE__{
      api: api || "",
      code: code || "ERROR",
      status: status || 0,
      detail: detail || "Z-AgentHub error",
      payload: payload
    }
  end

  @impl true
  def message(%__MODULE__{detail: detail, api: api, status: status}) do
    base = detail || "Z-AgentHub error"

    cond do
      status not in [0, nil] -> "agenthub: #{base} (API #{api}, status #{status})"
      is_binary(api) and api != "" -> "agenthub: #{base} (API #{api})"
      true -> "agenthub: #{base}"
    end
  end
end

defmodule ZAgentHub.Session do
  @moduledoc "A Z-AgentHub conversation session."
  defstruct id: "", title: "", agent: "", created_at: "", updated_at: "", messages: []
end

defmodule ZAgentHub.SessionList do
  @moduledoc "Response of list_sessions."
  defstruct sessions: [], count: 0
end

defmodule ZAgentHub.Task do
  @moduledoc "A Z-AgentHub task record."
  defstruct id: "", status: "", error: "", answer: "", result: nil
end

defmodule ZAgentHub.ChatOptions do
  @moduledoc "Options for a chat request."
  defstruct session_id: "", agent: "", wait: true
end

defmodule ZAgentHub.ChatResult do
  @moduledoc "Normalized result of a chat call."
  defstruct session_id: "", task_id: "", answer: "", task: %ZAgentHub.Task{}
end

defmodule ZAgentHub.Transport do
  @moduledoc "Behaviour abstracting the LingoFuse IPC call path for tests."
  @callback call(state :: term(), api :: String.t(), payload :: map(), timeout_ms :: pos_integer()) ::
              {:ok, map()} | {:error, term()}
  @callback close(state :: term()) :: term()
end

defmodule ZAgentHub.LingoFuseTransport do
  @moduledoc "Production transport over the vendored LingoFuse Elixir binding."
  @behaviour ZAgentHub.Transport

  alias LingoFuse.{DataHandle, Framework, Options}
  alias ZAgentHub.Error

  @impl true
  def call(state, api, payload, timeout_ms) do
    handle = DataHandle.new(api)

    try do
      case DataHandle.write_json(handle, payload) do
        {:ok, _size} ->
          case Framework.call(state.app_name, handle, timeout_ms) do
            {:ok, response} ->
              try do
                case DataHandle.read_json(response) do
                  {:ok, term} when is_map(term) ->
                    {:ok, term}

                  {:ok, _other} ->
                    {:error, Error.new(api, "INVALID_RESPONSE", "response is not a JSON object")}

                  {:error, reason} ->
                    {:error,
                     Error.new(api, "INVALID_RESPONSE", "cannot decode response: #{inspect(reason)}")}
                end
              after
                DataHandle.close(response)
              end

            {:error, :timeout} ->
              {:error, Error.new(api, "CALL_TIMEOUT", "API timed out or target unreachable")}
          end

        {:error, reason} ->
          {:error, Error.new(api, "CALL_FAILED", "cannot encode payload: #{inspect(reason)}")}
      end
    after
      DataHandle.close(handle)
    end
  end

  @impl true
  def close(_state) do
    try do
      Framework.exit_main_thread()
      Framework.shutdown()
    rescue
      _ -> :ok
    catch
      _, _ -> :ok
    end
  end

  def open(%ZAgentHub.Options{} = client_opts) do
    try do
      Framework.ensure_loaded!()
      timeout = max(client_opts.timeout_ms, 5_000)

      Options.put_quiet(true)
      Options.put_console_output(false)
      Options.put_overlap_connection(true)
      Options.put_wait_connection_ready_ok(true)
      Options.put_wait_connection_timeout(timeout)
      Framework.reset_prepare()

      case Framework.prepare_client(client_opts.endpoint, nil) do
        {:ok, _tag} ->
          :ok

        {:error, reason} ->
          throw(
            {:error,
             Error.new(
               "",
               "CONNECT_FAILED",
               "prepare_client rejected endpoint #{client_opts.endpoint}: #{inspect(reason)}"
             )}
          )
      end

      case Framework.prepare_done() do
        :ok -> :ok
        {:error, :already_started} -> :ok
      end

      unless Framework.main_thread?() do
        throw({:error, Error.new("", "CONNECT_FAILED", "LingoFuse main thread is not running")})
      end

      unless wait_for_api(client_opts.app_name, "service_info", timeout) do
        throw(
          {:error,
           Error.new(
             "service_info",
             "CONNECT_TIMEOUT",
             "target application '#{client_opts.app_name}' is not visible"
           )}
        )
      end

      {:ok, %{app_name: client_opts.app_name, timeout_ms: client_opts.timeout_ms}}
    catch
      {:error, %Error{} = err} ->
        {:error, err}

      kind, reason ->
        {:error,
         Error.new("", "CONNECT_FAILED", "LingoFuse startup failed: #{inspect({kind, reason})}")}
    end
  end

  defp wait_for_api(app_name, api_name, timeout_ms) do
    deadline = System.monotonic_time(:millisecond) + timeout_ms
    wait_for_api_loop(app_name, api_name, deadline)
  end

  defp wait_for_api_loop(app_name, api_name, deadline) do
    cond do
      Framework.api?(app_name, api_name) ->
        true

      System.monotonic_time(:millisecond) >= deadline ->
        false

      true ->
        Process.sleep(100)
        wait_for_api_loop(app_name, api_name, deadline)
    end
  end
end

defmodule ZAgentHub.Client do
  @moduledoc "Official Elixir client for the unified Z-AgentHub LingoFuse JSON protocol."

  alias ZAgentHub.{
    ChatOptions,
    ChatResult,
    Error,
    LingoFuseTransport,
    Options,
    Session,
    SessionList,
    Task
  }

  defstruct [:opts, :state_pid]

  @type t :: %__MODULE__{opts: Options.t(), state_pid: pid()}

  def new(%Options{} = opts \\ %Options{}) do
    opts = Options.normalize(opts)
    {:ok, pid} = Agent.start_link(fn -> %{transport: nil} end)
    %__MODULE__{opts: opts, state_pid: pid}
  end

  def new_default, do: new(%Options{})
  def options(%__MODULE__{opts: opts}), do: opts

  def set_transport(%__MODULE__{state_pid: pid} = client, transport) do
    Agent.update(pid, &%{&1 | transport: transport})
    client
  end

  def connect(%__MODULE__{} = client) do
    with {:ok, _transport} <- ensure_transport(client) do
      :ok
    end
  end

  def close(%__MODULE__{state_pid: pid}) do
    try do
      transport = Agent.get_and_update(pid, fn state -> {state.transport, %{state | transport: nil}} end)

      case transport do
        {mod, state} -> mod.close(state)
        _ -> :ok
      end

      Agent.stop(pid)
      :ok
    rescue
      _ -> :ok
    catch
      _, _ -> :ok
    end
  end

  def call_raw(%__MODULE__{} = client, api_name, payload \\ %{}) do
    api = api_name |> to_string() |> String.trim()

    if api == "" do
      {:error, Error.new("", "INVALID_ARGUMENT", "api name must not be empty")}
    else
      with {:ok, transport} <- ensure_transport(client) do
        request = normalize_payload(payload)

        request =
          if client.opts.token != "" and not Map.has_key?(request, "token") do
            Map.put(request, "token", client.opts.token)
          else
            request
          end

        {mod, state} = transport

        case mod.call(state, api, request, client.opts.timeout_ms) do
          {:ok, raw} when is_map(raw) ->
            {:ok, raw}

          {:ok, other} ->
            {:error, Error.new(api, "INVALID_RESPONSE", "response is not a JSON object", 0, other)}

          {:error, %Error{} = err} ->
            {:error, if(err.api == "", do: %{err | api: api}, else: err)}

          {:error, reason} ->
            {:error, Error.new(api, "CALL_FAILED", inspect(reason))}
        end
      end
    end
  end

  def service_info(%__MODULE__{} = client) do
    with {:ok, raw} <- call_raw(client, "service_info") do
      if raw["ok"] == false do
        {:error,
         Error.new(
           "service_info",
           "API_ERROR",
           error_message(raw, "service_info failed"),
           raw["status"] || 0,
           raw
         )}
      else
        {:ok, raw}
      end
    end
  end

  def health(client), do: request_data(client, "health")
  def manifest(client), do: request_data(client, "manifest")
  def tools(client), do: request_data(client, "tools")

  def create_session(%__MODULE__{} = client, title, agent \\ "default") do
    agent =
      case agent do
        nil -> "default"
        value -> if String.trim(to_string(value)) == "", do: "default", else: String.trim(to_string(value))
      end

    with {:ok, data} <- request_data(client, "create_session", %{"title" => title, "agent" => agent}),
         {:ok, session} <- decode_session(Map.get(data, "session"), "create_session") do
      {:ok, session}
    end
  end

  def list_sessions(%__MODULE__{} = client, limit \\ 0) do
    payload = if limit > 0, do: %{"limit" => limit}, else: %{}

    with {:ok, data} <- request_data(client, "list_sessions", payload),
         {:ok, sessions} <- decode_sessions(Map.get(data, "sessions", []), "list_sessions") do
      count =
        case data["count"] do
          value when is_integer(value) and value > 0 -> value
          _ -> length(sessions)
        end

      {:ok, %SessionList{sessions: sessions, count: count}}
    end
  end

  def get_session(%__MODULE__{} = client, session_id) do
    with {:ok, data} <- request_data(client, "get_session", %{"session_id" => session_id}),
         {:ok, session} <- decode_session(Map.get(data, "session"), "get_session") do
      {:ok, session}
    end
  end

  def delete_session(%__MODULE__{} = client, session_id) do
    with {:ok, _data} <- request_data(client, "delete_session", %{"session_id" => session_id}) do
      :ok
    end
  end

  def chat(%__MODULE__{} = client, message, opts \\ %ChatOptions{}) do
    opts =
      case opts do
        %ChatOptions{} = value -> value
        value when is_map(value) -> struct(ChatOptions, value)
      end

    payload = %{"message" => message, "wait" => opts.wait}

    payload =
      if is_binary(opts.session_id) and String.trim(opts.session_id) != "" do
        Map.put(payload, "session_id", String.trim(opts.session_id))
      else
        payload
      end

    payload =
      if is_binary(opts.agent) and String.trim(opts.agent) != "" do
        Map.put(payload, "agent", String.trim(opts.agent))
      else
        payload
      end

    with {:ok, data} <- request_data(client, "chat", payload) do
      task =
        case Map.get(data, "task") do
          value when is_map(value) -> decode_task(value)
          _ -> %Task{}
        end

      task_id =
        case data["task_id"] do
          value when is_binary(value) and value != "" -> value
          _ -> task.id
        end

      if task_id == "" do
        {:error, Error.new("chat", "INVALID_RESPONSE", "chat returned no task id")}
      else
        task = if task.id == "", do: %{task | id: task_id}, else: task

        {:ok,
         %ChatResult{
           session_id: string_field(data, "session_id"),
           task_id: task_id,
           task: task,
           answer: extract_answer(task)
         }}
      end
    end
  end

  # ---------------------------------------------------------------------------
  # Internals
  # ---------------------------------------------------------------------------

  defp ensure_transport(%__MODULE__{state_pid: pid, opts: opts}) do
    case Agent.get(pid, & &1.transport) do
      nil ->
        case LingoFuseTransport.open(opts) do
          {:ok, state} ->
            transport = {LingoFuseTransport, state}
            Agent.update(pid, &%{&1 | transport: transport})
            {:ok, transport}

          {:error, %Error{} = err} ->
            {:error, err}
        end

      transport ->
        {:ok, transport}
    end
  end

  defp normalize_payload(payload) when is_map(payload), do: payload
  defp normalize_payload(_), do: %{}

  defp request_data(%__MODULE__{} = client, api_name, payload \\ %{}) do
    with {:ok, raw} <- call_raw(client, api_name, payload) do
      cond do
        not Map.has_key?(raw, "ok") or not is_boolean(raw["ok"]) ->
          {:error,
           Error.new(api_name, "INVALID_RESPONSE", "response is missing the ok field", 0, raw)}

        raw["ok"] == false ->
          {:error,
           Error.new(
             api_name,
             "API_ERROR",
             error_message(raw, "API #{api_name} failed"),
             raw["status"] || 0,
             raw
           )}

        true ->
          case Map.get(raw, "data", %{}) do
            nil -> {:ok, %{}}
            data when is_map(data) -> {:ok, data}
            _ -> {:error, Error.new(api_name, "INVALID_RESPONSE", "data field is not a JSON object", 0, raw)}
          end
      end
    end
  end

  defp error_message(raw, fallback) do
    case raw["error"] do
      value when is_binary(value) and value != "" -> value
      _ -> fallback
    end
  end

  defp string_field(map, key) when is_map(map) do
    case Map.get(map, key) do
      value when is_binary(value) -> value
      _ -> ""
    end
  end

  defp decode_session(raw, api) when is_map(raw) do
    id = string_field(raw, "id")

    if String.trim(id) == "" do
      {:error, Error.new(api, "INVALID_RESPONSE", "session id is empty")}
    else
      {:ok,
       %Session{
         id: id,
         title: string_field(raw, "title"),
         agent: string_field(raw, "agent"),
         created_at: string_field(raw, "created_at"),
         updated_at: string_field(raw, "updated_at"),
         messages: Map.get(raw, "messages", [])
       }}
    end
  end

  defp decode_session(_, api) do
    {:error, Error.new(api, "INVALID_RESPONSE", "response contains no session")}
  end

  defp decode_sessions(list, api) when is_list(list) do
    Enum.reduce_while(list, {:ok, []}, fn raw, {:ok, acc} ->
      case decode_session(raw, api) do
        {:ok, session} -> {:cont, {:ok, [session | acc]}}
        {:error, err} -> {:halt, {:error, err}}
      end
    end)
    |> case do
      {:ok, sessions} -> {:ok, Enum.reverse(sessions)}
      error -> error
    end
  end

  defp decode_sessions(_other, _api), do: {:ok, []}

  defp decode_task(raw) when is_map(raw) do
    %Task{
      id: string_field(raw, "id"),
      status: string_field(raw, "status"),
      error: string_field(raw, "error"),
      answer: string_field(raw, "answer"),
      result: Map.get(raw, "result")
    }
  end

  defp extract_answer(%Task{result: result, answer: fallback}) do
    case result do
      %{"answer" => value} when is_binary(value) -> value
      _ -> if is_binary(fallback), do: fallback, else: ""
    end
  end
end