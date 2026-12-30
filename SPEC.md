# DitOS Specification v0.1.0-alpha

DitOS is an AI-native, universal microkernel operating system written in **[Dit](https://github.com/ditlang/Dit)** (`ditlang/Dit`). It is designed to scale from constrained **IoT** microcontrollers to **mobile**, **tablet**, **desktop**, and **mini PC** form factors from a single deterministic core.

## 1. Function ID Allocation

All v0.1.0 core modules fit within Dit's baseline `f0..f63` function ID range:

| Module | File | Function IDs | Responsibility |
| --- | --- | --- | --- |
| Kernel Core | `src/kernel/os_core.dt` | `f10..f13` | Version, boot state machine, monotonic tick, readiness |
| Scheduler | `src/kernel/os_sched.dt` | `f15..f19` | Round-robin task scheduler & preemption accounting |
| Memory | `src/kernel/os_mem.dt` | `f20..f23` | Fixed-budget arena/page allocation & OOM pressure |
| HAL | `src/hal/os_hal.dt` | `f25..f29` | Device profiles & capability flags |
| IPC | `src/ipc/os_ipc.dt` | `f30..f33` | Bounded capability-checked message bus |
| AI Agent | `src/agent/os_agent.dt` | `f35..f40` | Policy guard, risk limits, token budget, dispatch ledger |
| Shell | `src/shell/os_shell.dt` | `f42..f45` | Adaptive UI/compositor mode selector |
| Entry / Tests | `tests/core_test.dt` | `f0`, `f50` | 52-assertion deterministic suite |

## 2. Device Profiles (HAL)

| ID | Profile | Min RAM Budget | Display | Touch | Battery | Default Max Tasks | Default Shell |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `0` | IoT | 1 MB | No (headless) | No | Yes | 8 | `HeadlessCLI` (`0`) |
| `1` | Mobile | 2048 MB | Yes | Yes | Yes | 64 | `TouchMobile` (`1`, DitNative) |
| `2` | Tablet | 4096 MB | Yes | Yes | Yes | 96 | `TouchSplit` (`2`, DitNative) |
| `3` | Desktop | 4096 MB | Yes | No | No | 256 | `WindowedDesktop` (`3`, DitDesktop) |
| `4` | Mini PC | 4096 MB | Yes | No | No | 128 | `WindowedDesktop` (`3`, DitDesktop) |

## 3. Native AI Agent Runtime

Unlike bolted-on assistants, DitOS treats the AI Agent as a first-class OS subsystem communicating over the same capability-checked IPC bus (`src/ipc/os_ipc.dt`):

- **Modes**:
  - `0` (`off`): Agent execution disabled.
  - `1` (`assist`): Read/safe operations allowed up to configured risk limit; human-in-the-loop confirmation for elevated actions.
  - `2` (`auto`): Bounded autonomous execution strictly within policy & token budget.
- **Risk levels**:
  - `0` (`readonly`): Inspect system state, sensors, logs, files.
  - `1` (`safe_write`): Sandboxed workspace writes, non-destructive app actions.
  - `2` (`system`): Kernel/driver/network/privilege changes (blocked unless explicitly permitted).
- **Budgeting**: Every dispatched agent action deducts estimated tokens against a hard budget; over-budget calls are denied and recorded in `blocked_calls`.

## 4. Ecosystem Integration

```text
ditlang/Dit          → Compiler, type/effect system, ARM64 bootstrap, LLVM IR, freestanding embedded target
ditlang/DitOS        → Universal microkernel, HAL, IPC, native AI agent runtime, adaptive shell policy
ditlang/DitNative    → Touch UI framework for Mobile & Tablet shell modes
ditlang/DitDesktop   → Windowed shell & compositor backend for Desktop & Mini PC modes
ditlang/DitEditor    → Native code editor running on DitOS
```
