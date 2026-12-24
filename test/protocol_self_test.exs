defmodule ZAgentHub.FakeTransport do
  @moduledoc false
  @behaviour ZAgentHub.Transport

  @impl true
  def call(agent, api, payload, _timeout_ms) do
    Agent.get_and_update(agent, fn state ->
      result = state.handler.(api, payload)
      {result, %{state | calls: state.calls ++ [api]}}
    end)
  end

  @impl true
  def close(agent) do
    Agent.update(agent, &%{&1 | closed: true})
  end
end

defmodule ZAgentHub.ClientTest do
  use ExUnit.Case, async: false

  alias ZAgentHub.{ChatOptions, Client, Error, Options}

  defp envelope(data), do: {:ok, %{"ok" => true, "status" => 200, "data" => data}}

  defp fake_client(handler, token \\ "secret-token") do
    {:ok, agent} = Agent.start_link(fn -> %{handler: handler, calls: [], closed: false} end)
    client = Client.new(%Options{token: token})
    Client.set_transport(client, {ZAgentHub.FakeTransport, agent})
    {client, agent}
  end

  test "default options" do
    opts = Options.default()
    assert opts.endpoint == "ipc:z_agenthub"
    assert opts.app_name == "ZAgentHub"
    assert opts.timeout_ms == 10_000
    assert opts.token == ""
  end

  test "custom options are normalized" do
    client =
      Client.new(%Options{
        endpoint: " ipc:custom_hub ",
        app_name: " CustomHub ",
        timeout_ms: 1234,
        token: " token-value "
      })

    opts = Client.options(client)
    assert opts.endpoint == "ipc:custom_hub"
    assert opts.app_name == "CustomHub"
    assert opts.timeout_ms == 1234
    assert opts.token == "token-value"

    fallback = Client.options(Client.new(%Options{timeout_ms: 0}))
    assert fallback.timeout_ms == 10_000
    Client.close(client)
  end

  test "service_info returns the direct service object" do
    {client, _agent} =
      fake_client(fn
        "service_info", _payload -> {:ok, %{"name" => "Z-AgentHub", "version" => "1.0.0"}}
        api, _payload -> {:error, Error.new(api, "UNEXPECTED", "unexpected API")}
      end)

    assert {:ok, info} = Client.service_info(client)
    assert info["name"] == "Z-AgentHub"
    assert info["version"] == "1.0.0"
    Client.close(client)
  end

  test "envelope data is extracted and token is injected" do
    test_pid = self()

    {client, _agent} =
      fake_client(fn _api, payload ->
        send(test_pid, {:seen, payload})
        envelope(%{"ok" => true})
      end)

    assert {:ok, health} = Client.health(client)
    assert health["ok"] == true
    assert_receive {:seen, payload}
    assert payload["token"] == "secret-token"
    Client.close(client)
  end

  test "caller supplied token wins over the configured token" do
    test_pid = self()

    {client, _agent} =
      fake_client(fn _api, payload ->
        send(test_pid, {:seen, payload})
        envelope(%{})
      end)

    assert {:ok, _raw} = Client.call_raw(client, "metrics", %{"token" => "caller-token"})
    assert_receive {:seen, payload}
    assert payload["token"] == "caller-token"
    Client.close(client)
  end

  test "API error exposes status, code, message and API name" do
    {client, _agent} =
      fake_client(fn _api, _payload ->
        {:ok, %{"ok" => false, "status" => 400, "error" => "bad request", "data" => %{}}}
      end)

    assert {:error, %Error{} = err} = Client.get_session(client, "missing")
    assert err.status == 400
    assert err.code == "API_ERROR"
    assert err.detail == "bad request"
    assert err.api == "get_session"
    assert Exception.message(err) =~ "bad request"
    Client.close(client)
  end

  test "session lifecycle" do
    test_pid = self()

    {client, _agent} =
      fake_client(fn api, payload ->
        case api do
          "create_session" ->
            send(test_pid, {:create, payload})

            envelope(%{
              "session" => %{
                "id" => "sess_123",
                "title" => payload["title"],
                "agent" => payload["agent"]
              }
            })

          "get_session" ->
            envelope(%{"session" => %{"id" => payload["session_id"], "title" => "elixir-demo"}})

          "list_sessions" ->
            envelope(%{"count" => 1, "sessions" => [%{"id" => "sess_123", "title" => "elixir-demo"}]})

          "delete_session" ->
            envelope(%{"deleted" => true})
        end
      end)

    assert {:ok, created} = Client.create_session(client, "elixir-demo", "")
    assert created.id == "sess_123"
    assert created.agent == "default"
    assert_receive {:create, create_payload}
    assert create_payload["agent"] == "default"

    assert {:ok, loaded} = Client.get_session(client, created.id)
    assert loaded.id == "sess_123"
    assert loaded.title == "elixir-demo"

    assert {:ok, listed} = Client.list_sessions(client, 50)
    assert listed.count == 1
    assert length(listed.sessions) == 1

    assert :ok = Client.delete_session(client, created.id)
    Client.close(client)
  end

  test "chat extracts a nested answer and defaults wait to true" do
    test_pid = self()

    {client, _agent} =
      fake_client(fn _api, payload ->
        send(test_pid, {:chat_payload, payload})

        envelope(%{
          "session_id" => "sess_123",
          "task_id" => "task_456",
          "task" => %{
            "id" => "task_456",
            "status" => "succeeded",
            "result" => %{"answer" => "hello from hub"}
          }
        })
      end)

    assert {:ok, result} = Client.chat(client, "hi", %ChatOptions{session_id: "sess_123"})
    assert result.task_id == "task_456"
    assert result.session_id == "sess_123"
    assert result.answer == "hello from hub"
    assert_receive {:chat_payload, payload}
    assert payload["wait"] == true
    assert payload["session_id"] == "sess_123"
    Client.close(client)
  end

  test "transport errors keep their code" do
    {client, _agent} =
      fake_client(fn api, _payload ->
        {:error, Error.new(api, "CALL_FAILED", "transport down")}
      end)

    assert {:error, %Error{} = err} = Client.health(client)
    assert err.code == "CALL_FAILED"
    Client.close(client)
  end

  test "chat without a task id is rejected" do
    {client, _agent} =
      fake_client(fn _api, _payload ->
        envelope(%{"session_id" => "sess_123", "task" => %{"status" => "queued"}})
      end)

    assert {:error, %Error{} = err} = Client.chat(client, "hi", %ChatOptions{session_id: "sess_123"})
    assert err.code == "INVALID_RESPONSE"
    assert err.detail =~ "no task id"
    Client.close(client)
  end

  test "close is idempotent and closes the transport" do
    {client, agent} = fake_client(fn _api, _payload -> envelope(%{}) end)
    assert :ok = Client.connect(client)
    assert :ok = Client.close(client)
    assert :ok = Client.close(client)
    assert Agent.get(agent, & &1.closed) == true
  end
end