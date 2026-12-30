# DitOS Architecture

DitOS is structured as a compact, deterministic **microkernel** with strict separation between kernel primitives, hardware abstraction, capability-checked IPC, adaptive UI shells, and the built-in AI Agent subsystem.

```mermaid
flowchart TD
    A["AI Agent Runtime (os_agent.dt)"] --> IPC["Capability IPC Bus (os_ipc.dt)"]
    S["Adaptive Shell (os_shell.dt)"] --> IPC
    DN["DitNative (Mobile / Tablet)"] -.-> S
    DD["DitDesktop (Desktop / Mini PC)"] -.-> S
    CLI["Headless CLI (IoT)"] -.-> S
    IPC --> K["Microkernel Core (os_core.dt / os_sched.dt / os_mem.dt)"]
    K --> HAL["Hardware Abstraction Layer (os_hal.dt)"]
    HAL --> D0["IoT / MCU"]
    HAL --> D1["Mobile"]
    HAL --> D2["Tablet"]
    HAL --> D3["Desktop"]
    HAL --> D4["Mini PC"]
```

## Design Principles

1. **Pure Dit Core**: All kernel state machines, scheduler policy, memory accounting, HAL profiles, IPC gating, shell selection, and AI agent guardrails are written purely in Dit (`.dt`).
2. **One Core, All Form Factors**:
   - **IoT**: Freestanding, headless (`Dit` `embedded` target), minimal RAM & task budget, agent controlled over serial/IPC.
   - **Mobile & Tablet**: Battery-aware touch shell powered by `DitNative` with graphical AI agent overlay.
   - **Desktop & Mini PC**: Multi-window compositor shell powered by `DitDesktop` with full multitasking budgets.
3. **Safety by Construction**:
   - Dit's effect system (`@i`, `@f`, `@t`, `@n`, `@m`) separates pure kernel policy from side-effecting drivers.
   - All inter-subsystem messages pass through capability-checked IPC.
   - Every AI agent action is gated by mode, risk level, and hard token budget before dispatch.
4. **AI-Native from Day Zero**:
   - Designed so local SLMs / remote LLM backends plug directly into the IPC tool bus with deterministic audit counters (`approved_calls`, `blocked_calls`, `tokens_used`).

## Next Milestones

- **v0.2**: Hardware boot stubs (`ARM64` / `RISC-V` / `x86_64`) and freestanding `no_std` entrypoints using `dit embedded`.
- **v0.3**: Persistent capability tokens, VFS abstraction, and driver sandbox isolation.
- **v0.4**: On-device AI Agent host bridge (intent parser, tool registry, local/cloud model adapter, voice/text HUD).
- **v0.5**: QEMU boot images for IoT, Mobile/Tablet (`DitNative`), and Desktop/Mini PC (`DitDesktop`).
