# LingoFuse-elixirAgent

> **Z-series open-source navigation**: this project is part of the Z-series open-source ecosystem. Project entry [github.com/PassByYou888/Z-AgentHub](https://github.com/PassByYou888/Z-AgentHub) · Capability and download overview [zpascal.net](https://zpascal.net/) · Desktop workbench [Z-Studio](https://zpascal.net/zstudio.html) · GitHub [@PassByYou888](https://github.com/PassByYou888) · Feedback [Issues](https://github.com/PassByYou888/LingoFuse-elixirAgent/issues)

> Chinese version: [readme_zh.md](readme_zh.md) | English version: [readme.md](readme.md)

Official **Elixir** client for the unified **Z-AgentHub** LingoFuse JSON protocol. It connects to `ipc:z_agenthub` / `ZAgentHub` through a vendored Elixir NIF binding and exposes sessions, chat, tools, health, manifest and raw API calls with idiomatic `{:ok, value}` / `{:error, %ZAgentHub.Error{}}` results.

- Language: Elixir 1.15+ (OTP 29 verified)
- Transport: LingoFuse IPC through the vendored NIF
- Protocol: Z-AgentHub 1.1.x (22 APIs / 21 tools)
- Dependencies: none in `mix.exs`

<!-- z-agenthub-language-fit-start -->

## Elixir: thousands of live sessions, supervised instead of babysat

Elixir teams build systems where many conversations happen at once and a single failure should not take down the rest. That is exactly the shape of Agent work at scale: many sessions, long-lived connections and tools that must recover cleanly.

### What this client makes possible on the BEAM

- Run one supervised connection agent per session and call the vendored NIF transport to Z-AgentHub, keeping session state isolated.
- Let the Hub own model access and planning while Elixir handles concurrency, back-pressure and recovery around each Agent interaction.
- Share the same protocol with IoT, support or messaging clients so a session started by a sensor can be continued by a human operator.

### Why OTP is powerful but hard to learn in a hurry

- Supervision trees, processes and message flows are hard to reason about under deadline pressure; one misplaced link changes failure behavior.
- Distributed messaging and hot upgrades are powerful, but debugging a recovery path takes experienced eyes.
- The Elixir ecosystem is smaller, so protocol and tooling choices need to be deliberate rather than copied from another stack.

### Load pattern: ordinary service vs. Elixir and Hub

| Load pattern | Ordinary service | Elixir + Z-AgentHub |
| --- | --- | --- |
| Many live chats | Thread and queue tuning | Supervised per-session agent |
| One session fails | Blast radius is unclear | Isolated process failure |
| Long-running task | Manual retry handling | Supervision and Hub state |

### A supervision tree around Agent sessions

```mermaid
flowchart TD
    Sup["Session supervisor"] --> A1["Connection agent A"]
    Sup --> A2["Connection agent B"]
    Sup --> A3["Connection agent C"]
    A1 --> NIF["LingoFuse NIF transport"]
    A2 --> NIF
    A3 --> NIF
    NIF --> Hub["Z-AgentHub runtime"]
    Hub --> Tools["Models and shared sessions"]
```

Z-AgentHub handles reasoning and shared session state; Elixir keeps concurrency and failure isolation. This repository supplies the Elixir client, transport agent, NIF binding and probe.

---

## Architecture

```mermaid
flowchart LR
  App["Elixir application"] --> Client["ZAgentHub.Client"]
  Client --> Agent["Connection Agent"]
  Agent --> Transport["LingoFuseTransport"]
  Transport --> NIF["lingofuse_nif.dll"]
  NIF --> LF["LingoFuse IPC"]
  LF --> Hub["Z-AgentHub"]
  Client -. unit tests .-> Fake["FakeTransport"]
```

The client shares the same endpoint, JSON envelopes and API names as the Pascal, C++, C#, TypeScript, Go, Rust, Java, Python, Ruby, Dart and Nim clients.

## Requirements

| Component | Requirement |
| --- | --- |
| Elixir | 1.15 or newer (1.20 verified) |
| Erlang/OTP | 27 or newer (`:json` module used) |
| Runtime | LingoFuse x64 runtime DLLs |
| NIF | Prebuilt `nif/lingofuse_nif.dll` included |

Set `LF_BINARY` or add the LingoFuse runtime directory to `PATH`. If the NIF must be rebuilt for another OTP version, use clang and `mix lingofuse.build_nif`.

## Build and test

```powershell
.\build.ps1
.\test.ps1
```

`build.ps1` compiles the project, builds `bin\z_agenthub_probe`, and leaves the escript runnable with `escript`. `test.ps1` runs the ExUnit suite.

## Quick start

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

Add a token when the hub enables authentication:

```elixir
client = Client.new(%Options{token: "your-token"})
```

The token is added to every request unless the payload already contains a `token` field.

## Client API

| API | Purpose |
| --- | --- |
| `service_info` | Read service name, version and API list |
| `health` / `manifest` / `tools` | Read hub health and capabilities |
| `create_session` / `list_sessions` | Create and list sessions |
| `get_session` / `delete_session` | Read and delete one session |
| `chat` | Send a message and normalize the answer |
| `call_raw` | Call any of the 22 APIs directly |
| `set_transport` | Inject a custom transport for tests |

Business responses return `{:ok, data}` after checking the `ok` envelope; failures return `{:error, %ZAgentHub.Error{}}` with `api`, `code`, `status`, `detail` and `payload`. `service_info/1` returns the direct service map. `Client` owns a small connection Agent so multiple calls reuse one LingoFuse link.

## Probe

```powershell
escript .\bin\z_agenthub_probe --title "Elixir Probe" --keep-session
escript .\bin\z_agenthub_probe --session sess_xxx --delete-session
```

Supported flags: `--endpoint`, `--app`, `--token`, `--timeout`, `--session`, `--title`, `--keep-session`, `--delete-session`, `--chat`, `--help`.

Environment defaults: `Z_AGENTHUB_ENDPOINT`, `Z_AGENTHUB_APP`, `Z_AGENTHUB_TOKEN`, `Z_AGENTHUB_SESSION`.

## Verified interoperability

- 11 ExUnit tests pass with zero compiler warnings.
- Real IPC against Z-AgentHub 1.1.1 returns 22 APIs, 21 tools, `health_ok = true`.
- Shared session `sess_d0dbee4fcfca` was created by Elixir, joined by Go, then read and deleted by Elixir.

Official client repositories now cover Pascal v1/v3, C++, C#/.NET, TypeScript, Go, Rust, Java, Python, Ruby, Dart, Nim and Elixir.

## Project layout

```text
LingoFuse-elixirAgent/
├─ lib/z_agenthub.ex           Client, types and LingoFuse transport
├─ lib/z_agenthub_probe.ex     Interoperability probe CLI
├─ lib/lingofuse.ex            Vendored LingoFuse Elixir binding
├─ lib/lingofuse/**            Binding modules
├─ c_src/**                    NIF source for rebuilding
├─ nif/lingofuse_nif.dll       Prebuilt NIF (OTP 29 / x64)
├─ test/protocol_self_test.exs ExUnit protocol suite
├─ mix.exs                     Mix project and escript config
├─ build.ps1 / test.ps1        Build and test entry points
└─ README.md / README_zh.md
```

## Notes and boundaries

- Verified on Windows x64 with Elixir 1.20.5, Erlang/OTP 29, the bundled NIF and Z-AgentHub 1.1.1.
- Linux/macOS were not tested; rebuild the NIF for the target platform and OTP version.
- The prebuilt NIF matches OTP 29 / ERTS 17.1. Other OTP versions should run `mix lingofuse.build_nif` with clang available.
- The client does not spawn a hub; start Z-AgentHub first and make sure its runtime DLLs are reachable.
- `chat/3` requires a task id in the response and returns `INVALID_RESPONSE` when it is missing.

## License

MIT

## Licensing and legal risk self-assessment checklist

> This checklist is an engineering self-assessment. It is not legal advice and does not warrant clean title; read the root `LICENSE`, `THIRD_PARTY_NOTICES.md` and `LICENSES/` before use or distribution.

- **Root license**: MIT (see the root `LICENSE`); third-party components (if any) retain their own licenses.
- **Source redistribution**: keep the root `LICENSE`, copyright notices, source-file headers and third-party license notices; when modifying third-party files, keep the original notices and state the changes.
- **Binary and model distribution**: ship this repository's license and third-party notices with the package; if Release assets contain third-party libraries or models, attach their full license texts and attribution as required upstream.
- **Commercial / closed-source distribution**: you may use the original parts after retaining the copyright and license notices; if GPL/LGPL/proprietary third-party files are included, check their obligations item by item and replace them or obtain a license first.
- **Patents and standards**: where codecs, algorithms, models or industry standards are involved, the repository license grants no patent license; perform your own FTO / patent assessment before commercial distribution.
- **No warranty**: the software is provided "as is", without warranties of merchantability, fitness for a particular purpose or non-infringement; use at your own risk.
- **Conclusion**: if you cannot accept any residual risk above, replace the relevant components, obtain a license, or stop using or distributing the project.
