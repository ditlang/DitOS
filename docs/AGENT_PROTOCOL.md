# DitOS AI Agent IPC Tool-Calling Protocol (`v1`)

All communication between the **AI Agent runtime** (`src/agent/os_agent.dt`), the **adaptive shell** (`DitNative` / `DitDesktop` / `HeadlessCLI`), and **system tools/drivers** flows through the bounded, capability-checked IPC bus (`src/ipc/os_ipc.dt`) using the fixed-layout `v1` frame format implemented in `src/agent/os_agent_proto.dt`.

## 1. Frame Format

Every IPC frame uses a compact, deterministic 32-bit word layout compatible with freestanding IoT targets (no heap allocation, no JSON parser in the kernel):

| Field | Value / Encoding | Notes |
| --- | --- | --- |
| `magic` | `17473` (`0x4441`, `"DA"`) | Identifies a DitOS Agent frame |
| `version` | `1` | Protocol version |
| `header` | `msg_type * 65536 + risk_level * 4096 + tool_id` | Packed by `os_proto_pack_header` (`f47`) |
| `req_id` | `i32` | Caller-assigned correlation ID |
| `est_tokens` | `i32` | Estimated token cost checked against budget |
| `payload_ptr` | `i32` | Offset/handle into shared arena or IPC ring |
| `payload_len` | `i32` | Payload byte length |

## 2. Message Types

| Code | Name | Direction | Purpose |
| --- | --- | --- | --- |
| `1` | `REQUEST` | Agent → Guard | Request execution of a tool call |
| `2` | `ALLOW` | Guard → Tool | Policy & budget passed; execute tool |
| `3` | `DENY` | Guard → Agent | Blocked by mode, risk policy, or token budget |
| `4` | `RESULT` | Tool → Agent | Tool execution completed with output handle |
| `5` | `ERROR` | Any → Caller | Protocol or runtime failure code |
| `6` | `CANCEL` | User/Shell → Agent | Abort an in-flight tool call |

## 3. Built-in Tool Registry IDs (`0..4095`)

| Tool ID | Name | Risk Level | Description |
| --- | --- | --- | --- |
| `1` | `sys.status` | `0` (`readonly`) | Read kernel tick, RAM pressure, task count |
| `2` | `hal.sensor` | `0` (`readonly`) | Read IoT/mobile sensor values |
| `3` | `fs.read` | `0` (`readonly`) | Read capability-scoped file or directory |
| `4` | `fs.write` | `1` (`safe_write`) | Write inside sandboxed workspace |
| `5` | `shell.notify` | `1` (`safe_write`) | Push notification to `DitNative` / `DitDesktop` HUD |
| `6` | `net.fetch` | `1` (`safe_write`) | Outbound network request via capability token |
| `7` | `pkg.manage` | `2` (`system`) | Install/remove system package (requires confirmation) |
| `8` | `sys.power` | `2` (`system`) | Reboot, suspend, or power profile switch |

## 4. Error Codes

| Code | Name | Meaning |
| --- | --- | --- |
| `0` | `OK` | Frame valid |
| `1` | `BAD_MAGIC` | `magic != 17473` (`0x4441`) |
| `2` | `BAD_VERSION` | `version != 1` |
| `3` | `BAD_TYPE` | `msg_type` outside `1..6` |
| `4` | `RISK_DENIED` | Tool risk exceeds agent `risk_limit` or mode is `off` |
| `5` | `BUDGET_EXCEEDED` | `tokens_used + est_tokens > token_budget` |
| `6` | `IPC_FULL` | Target IPC ring buffer at capacity |
| `7` | `TIMEOUT` | Tool did not respond within deadline |

## 5. Dispatch Flow

```mermaid
sequenceDiagram
    participant A as AI Agent (os_agent.dt)
    participant P as Proto Validator (os_agent_proto.dt)
    participant G as Policy Guard + IPC (os_ipc.dt)
    participant U as User / Shell HUD
    participant T as Tool / Driver

    A->>P: REQUEST (magic, version, packed header, est_tokens)
    P-->>G: os_proto_validate() == 0 (OK)
    G->>G: os_agent_dispatch(agent, risk, est_tokens)
    alt Denied (mode=off, risk>limit, over budget)
        G-->>A: DENY (error 4 or 5)
    else Allowed (within policy & budget)
        opt Assist mode & elevated risk
            G->>U: Confirm tool call
            U-->>G: Approved
        end
        G->>T: ALLOW (tool_id, payload_ptr)
        T-->>A: RESULT (output handle)
    end
```

## 6. Device Behavior

- **IoT (`HeadlessCLI`)**: No graphical confirmation HUD; runs strictly in `off` or bounded `auto` (`risk_limit = 0` or `1`) over serial/UART/IPC.
- **Mobile & Tablet (`DitNative`)**: Graphical confirmation sheet for `assist` mode and compact token-usage indicator.
- **Desktop & Mini PC (`DitDesktop`)**: Full overlay HUD with live tool-call audit log (`approved_calls`, `blocked_calls`, `tokens_used`).
