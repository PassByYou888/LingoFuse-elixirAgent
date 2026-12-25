# LingoFuse-elixirAgent

> **Z 系开源项目导航**：本项目属于 Z 系开源生态。项目入口 [github.com/PassByYou888/Z-AgentHub](https://github.com/PassByYou888/Z-AgentHub) · 能力与下载总览 [zpascal.net](https://zpascal.net/) · 桌面工作台 [Z-Studio](https://zpascal.net/zstudio.html) · 开源主页 [GitHub @PassByYou888](https://github.com/PassByYou888) · 问题反馈 [Issues](https://github.com/PassByYou888/LingoFuse-elixirAgent/issues)

> 中文版：[readme_zh.md](readme_zh.md) | English version: [readme.md](readme.md)

**Z-AgentHub** 统一 LingoFuse JSON 协议的官方 **Elixir** 客户端。通过内置 Elixir NIF 绑定连接 `ipc:z_agenthub` / `ZAgentHub`，以地道的 `{:ok, value}` / `{:error, %ZAgentHub.Error{}}` 形式提供会话、聊天、工具、健康检查、能力清单和原始 API 调用。

- 语言：Elixir 1.15+（已实测 OTP 29）
- 传输：内置 NIF，走 LingoFuse IPC
- 协议：Z-AgentHub 1.1.x（22 APIs / 21 tools）
- 依赖：`mix.exs` 无第三方依赖

<!-- z-agenthub-language-fit-start -->

## Elixir：成千上万会话同时在线，靠监督树而不是人工盯着

Elixir 团队擅长的系统，是一边发生很多对话、一边保证单个故障不拖垮整体。Agent 规模化后正是这个形态：大量会话、长连接，以及必须干净恢复的工具调用。

### 在 BEAM 上，这个客户端能实现什么

- 每个会话一个受监督的连接 Agent，通过内置 NIF 传输调用 Z-AgentHub，会话状态彼此隔离。
- 模型访问和规划交给 Hub，Elixir 负责每次 Agent 交互周围的并发、背压和恢复。
- 与 IoT、客服或消息客户端共享协议，传感器发起的会话可以由人工坐席继续处理。

### OTP 很强，但为什么临时上手很难

- 监督树、进程和消息流在赶工时很难想清楚；一个放错位置的 link 就会改变故障行为。
- 分布式消息和热升级很强，但排查恢复路径需要经验丰富的人。
- Elixir 生态相对小，协议和工具选型必须有意选择，不能照搬别的栈。

### 负载形态：普通服务与 Elixir 加 Hub

| 负载形态 | 普通服务 | Elixir 加 Z-AgentHub |
| --- | --- | --- |
| 大量在线会话 | 调线程和队列 | 每会话受监督 Agent |
| 单个会话失败 | 影响范围不清晰 | 进程隔离故障 |
| 长时任务 | 手写重试逻辑 | 监督树加 Hub 状态 |

### 包住 Agent 会话的监督树

```mermaid
flowchart TD
    Sup["会话监督者"] --> A1["连接 Agent A"]
    Sup --> A2["连接 Agent B"]
    Sup --> A3["连接 Agent C"]
    A1 --> NIF["LingoFuse NIF 传输"]
    A2 --> NIF
    A3 --> NIF
    NIF --> Hub["Z-AgentHub 运行时"]
    Hub --> Tools["模型与共享会话"]
```

推理和共享会话状态归 Z-AgentHub；Elixir 守住并发与故障隔离。本仓库提供 Elixir 客户端、传输 Agent、NIF 绑定和探针。

---

## 架构

```mermaid
flowchart LR
  App["Elixir 应用"] --> Client["ZAgentHub.Client"]
  Client --> Agent["连接 Agent"]
  Agent --> Transport["LingoFuseTransport"]
  Transport --> NIF["lingofuse_nif.dll"]
  NIF --> LF["LingoFuse IPC"]
  LF --> Hub["Z-AgentHub"]
  Client -. 单元测试 .-> Fake["FakeTransport"]
```

本客户端与 Pascal、C++、C#、TypeScript、Go、Rust、Java、Python、Ruby、Dart、Nim 官方客户端使用相同的端点、JSON 信封和 API 名称。

## 环境要求

| 组件 | 要求 |
| --- | --- |
| Elixir | 1.15 或更高（已实测 1.20） |
| Erlang/OTP | 27 或更高（使用 `:json`） |
| 运行时 | LingoFuse x64 运行时 DLL |
| NIF | 已包含预编译 `nif/lingofuse_nif.dll` |

将 LingoFuse 运行时目录加入 `PATH` 或设置 `LF_BINARY`。若需为其他 OTP 版本重建 NIF，请使用 clang 并运行 `mix lingofuse.build_nif`。

## 构建与测试

```powershell
.\build.ps1
.\test.ps1
```

`build.ps1` 编译工程并生成 `bin\z_agenthub_probe`，可用 `escript` 直接运行；`test.ps1` 执行 ExUnit 测试套件。

## 快速开始

```elixir
alias ZAgentHub.{ChatOptions, Client, Options}

client = Client.new(%Options{endpoint: "ipc:z_agenthub", app_name: "ZAgentHub"})

try do
  :ok = Client.connect(client)
  {:ok, info} = Client.service_info(client)
  {:ok, _health} = Client.health(client)
  {:ok, _tools} = Client.tools(client)

  {:ok, session} = Client.create_session(client, "elixir demo", "default")
  {:ok, _loaded} = Client.get_session(client, session.id)

  {:ok, reply} = Client.chat(client, "hello", %ChatOptions{session_id: session.id})
  IO.puts(reply.answer)

  :ok = Client.delete_session(client, session.id)
after
  Client.close(client)
end
```

启用鉴权时设置 token：

```elixir
client = Client.new(%Options{token: "your-token"})
```

除非请求体已包含 `token` 字段，否则客户端会自动注入配置的 token。

## 客户端 API

| API | 用途 |
| --- | --- |
| `service_info` | 读取服务名、版本与 API 清单 |
| `health` / `manifest` / `tools` | 读取健康状态与能力清单 |
| `create_session` / `list_sessions` | 创建与会话列表 |
| `get_session` / `delete_session` | 读取与删除单个会话 |
| `chat` | 发送消息并归一化答案 |
| `call_raw` | 直接调用 22 个 API 中的任意一个 |
| `set_transport` | 注入测试用 Transport |

业务响应校验 `ok` 后返回 `{:ok, data}`；失败返回 `{:error, %ZAgentHub.Error{}}`，包含 `api`、`code`、`status`、`detail`、`payload`。`service_info/1` 直接返回服务 map。`Client` 持有一个连接 Agent，多次调用可复用同一条 LingoFuse 链路。

## 探针

```powershell
escript .\bin\z_agenthub_probe --title "Elixir Probe" --keep-session
escript .\bin\z_agenthub_probe --session sess_xxx --delete-session
```

支持参数：`--endpoint`、`--app`、`--token`、`--timeout`、`--session`、`--title`、`--keep-session`、`--delete-session`、`--chat`、`--help`。

环境变量默认值：`Z_AGENTHUB_ENDPOINT`、`Z_AGENTHUB_APP`、`Z_AGENTHUB_TOKEN`、`Z_AGENTHUB_SESSION`。

## 互通验证

- 11 项 ExUnit 测试通过，编译器零警告。
- 真实 IPC 连接 Z-AgentHub 1.1.1：22 APIs、21 tools、`health_ok = true`。
- 共享会话 `sess_d0dbee4fcfca`：Elixir 创建 → Go 加入读取 → Elixir 读取并删除。

官方客户端已覆盖 Pascal v1/v3、C++、C#/.NET、TypeScript、Go、Rust、Java、Python、Ruby、Dart、Nim、Elixir。

## 目录结构

```text
LingoFuse-elixirAgent/
├─ lib/z_agenthub.ex           客户端、类型与 LingoFuse 传输
├─ lib/z_agenthub_probe.ex     互通探针 CLI
├─ lib/lingofuse.ex            内置 LingoFuse Elixir 绑定
├─ lib/lingofuse/**            绑定子模块
├─ c_src/**                    NIF 源码（可重建）
├─ nif/lingofuse_nif.dll       预编译 NIF（OTP 29 / x64）
├─ test/protocol_self_test.exs ExUnit 协议测试
├─ mix.exs                     Mix 工程与 escript 配置
├─ build.ps1 / test.ps1        构建与测试入口
└─ README.md / README_zh.md
```

## 说明与边界

- 已在 Windows x64、Elixir 1.20.5、Erlang/OTP 29、内置 NIF 与 Z-AgentHub 1.1.1 上验证。
- Linux/macOS 未实测；需为目标平台与 OTP 版本重建 NIF。
- 预编译 NIF 对应 OTP 29 / ERTS 17.1；其他 OTP 版本请用 clang 执行 `mix lingofuse.build_nif`。
- 客户端不负责启动 Hub，请先启动 Z-AgentHub 并保证运行时 DLL 可被加载。
- `chat/3` 要求响应携带任务 ID，缺失时返回 `INVALID_RESPONSE`。

## 许可证

MIT
