# DitOS

An AI-native, universal microkernel operating system written in **[Dit](https://github.com/ditlang/Dit)** — designed to run across **IoT**, **mobile**, **tablet**, **desktop**, and **mini PC** devices from a single ultra-compact, deterministic core.

## Vision

- **One OS, every device**: Adaptive Hardware Abstraction Layer (`src/hal/os_hal.dt`) and shell selector (`src/shell/os_shell.dt`) scale cleanly from headless IoT devices to touch-first Mobile/Tablet shells (**[DitNative](https://github.com/ditlang/DitNative)**) and windowed Desktop/Mini PC environments (**[DitDesktop](https://github.com/ditlang/DitDesktop)**).
- **Written in Dit**: Core kernel state, scheduling, memory accounting, IPC gating, shell selection, and agent guardrails are pure `.dt` modules leveraging Dit's compact syntax and effect system.
- **Built-in AI Agent**: An AI agent runtime (`src/agent/os_agent.dt`) is a first-class OS subsystem — policy-guarded by execution mode (`off`/`assist`/`auto`), risk tier (`readonly`/`safe_write`/`system`), and hard token budgets over capability-checked IPC.

## Ecosystem

```text
ditlang/Dit          → Compiler & language (ARM64 bootstrap, LLVM IR, freestanding embedded)
ditlang/DitOS        → Universal AI-native microkernel OS
ditlang/DitNative    → Cross-platform touch UI framework (Mobile & Tablet)
ditlang/DitDesktop   → Windowed desktop shell framework (Desktop & Mini PC)
ditlang/DitEditor    → Compact code editor written in Dit
```

## Project Layout

```text
DitOS/
├── src/
│   ├── kernel/
│   │   ├── os_core.dt     # f10..f13: boot state machine, monotonic tick, readiness
│   │   ├── os_sched.dt    # f15..f19: deterministic round-robin task scheduler
│   │   └── os_mem.dt      # f20..f23: fixed-budget arena/page memory accounting
│   ├── hal/
│   │   └── os_hal.dt      # f25..f29: device profiles (IoT, Mobile, Tablet, Desktop, Mini PC)
│   ├── ipc/
│   │   └── os_ipc.dt      # f30..f33: bounded capability-checked message bus
│   ├── agent/
│   │   ├── os_agent.dt        # f35..f40: native AI agent policy, risk tiers & token budget
│   │   └── os_agent_proto.dt  # f46..f49: IPC v1 tool-calling frame codec & validator
│   └── shell/
│       └── os_shell.dt        # f42..f45: adaptive shell selector (Headless / DitNative / DitDesktop)
├── boot/
│   ├── boot_kernel.dt         # Freestanding no_std boot entrypoint (dit embedded)
│   ├── arm64/start.S          # AArch64 boot stub
│   ├── riscv/start.S          # RISC-V boot stub
│   ├── x86_64/start.S         # x86_64 boot stub
│   ├── linker/                # Minimal linker scripts (arm64, riscv, x86_64)
│   └── README.md
├── examples/
│   └── boot_sim.dt            # Minimal boot + AI agent dispatch simulation
├── tests/
│   └── core_test.dt           # 58/58 deterministic pure-Dit assertions
├── docs/
│   ├── ARCHITECTURE.md        # Architecture diagram & design principles
│   └── AGENT_PROTOCOL.md      # AI Agent IPC v1 tool-calling protocol spec
├── SPEC.md                    # v0.1.0-alpha module, profile & agent specification
└── ditos                      # Helper CLI (check, build-boot, test, sim, info)
```

## Quickstart

```sh
# Check pure-Dit modules
./ditos check

# Build freestanding boot_kernel.o via dit embedded (host|rv32imc|thumbv6m|thumbv7em)
./ditos build-boot host

# Run deterministic 58/58 assertion suite (requires native Dit binary)
./ditos test

# Run boot & AI agent dispatch simulation
./ditos sim

# Show OS summary
./ditos info
```

## Roadmap

- [x] Repository scaffold & ecosystem conventions (`MIT OR Apache-2.0`)
- [x] Pure-Dit microkernel core (`os_core.dt`, `os_sched.dt`, `os_mem.dt`)
- [x] Universal HAL device profiles (`IoT`, `Mobile`, `Tablet`, `Desktop`, `Mini PC`)
- [x] Bounded capability-checked IPC bus (`os_ipc.dt`)
- [x] Native AI Agent policy & token-budget runtime (`os_agent.dt`)
- [x] AI Agent IPC `v1` tool-calling protocol (`os_agent_proto.dt`, `docs/AGENT_PROTOCOL.md`)
- [x] Adaptive shell selector (`HeadlessCLI`, `DitNative`, `DitDesktop`)
- [x] Freestanding boot stubs (`ARM64`, `RISC-V`, `x86_64`) & `dit embedded` boot kernel (`boot/`)
- [x] 58-assertion deterministic test suite (`tests/core_test.dt`) & boot simulation (`examples/boot_sim.dt`)
- [ ] Virtual filesystem (VFS) & driver capability sandboxing
- [ ] AI Agent local SLM / remote LLM host adapter & live HUD bridge
- [ ] QEMU demo images for IoT, Mobile, Tablet, Desktop, and Mini PC

## License

Licensed under either of:

- Apache License, Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE) or https://www.apache.org/licenses/LICENSE-2.0)
- MIT License ([LICENSE-MIT](LICENSE-MIT) or https://opensource.org/licenses/MIT)

at your option (`MIT OR Apache-2.0`).
