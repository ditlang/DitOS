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
│   │   ├── os_ipc.dt            # f30..f33: bounded capability-checked message bus
│   │   └── os_cap.dt            # f55..f58: capability token bitmask & tool mapping
│   ├── fs/
│   │   └── os_vfs.dt            # f51..f54: in-memory VFS quota & file accounting
│   ├── agent/
│   │   ├── os_agent.dt          # f35..f40: native AI agent policy, risk tiers & token budget
│   │   ├── os_agent_proto.dt    # f46..f49: IPC v1 tool-calling frame codec & validator
│   │   └── os_agent_dispatch.dt # f59..f61: tool-calling dispatcher (proto + caps + policy)
│   └── shell/
│       └── os_shell.dt          # f42..f45: adaptive shell selector (Headless / DitNative / DitDesktop)
├── boot/
│   ├── boot_kernel.dt           # Freestanding no_std boot entrypoint (dit embedded)
│   ├── uart_demo.dt             # Freestanding pure-Dit UART banner ("DitOS booted\r\n")
│   ├── arm64/                   # AArch64 boot & PL011 UART demo stubs
│   ├── riscv/                   # RISC-V boot & NS16550 UART demo stubs
│   ├── x86_64/start.S           # x86_64 boot stub
│   ├── linker/                  # Minimal linker scripts (arm64, riscv, x86_64)
│   └── README.md
├── tools/
│   ├── test_linux.sh            # Linux native test runner (Dit ditc.ll + clang)
│   └── qemu_uart_demo.sh        # ARM64 / RISC-V UART boot demo builder
├── .github/workflows/ci.yml     # Automated CI (check, 77/77 tests, sim, no_std & UART builds)
├── examples/
│   └── boot_sim.dt              # Minimal boot + AI agent dispatch simulation
├── tests/
│   └── core_test.dt             # 77/77 deterministic pure-Dit assertions
├── docs/
│   ├── ARCHITECTURE.md          # Architecture diagram & design principles
│   └── AGENT_PROTOCOL.md        # AI Agent IPC v1 tool-calling protocol spec
├── SPEC.md                      # v0.1.0-alpha module, profile & agent specification
└── ditos                        # Helper CLI (check, build-boot, test, sim, info)
```

## Quickstart

```sh
# Check pure-Dit modules
./ditos check

# Run deterministic 77/77 assertion suite (uses native Dit or Linux ditc.ll + clang)
./ditos test

# Run boot & AI agent dispatch simulation
./ditos sim

# Build freestanding boot_kernel.o via dit embedded (host|rv32imc|thumbv6m|thumbv7em)
./ditos build-boot host

# Build ARM64 / RISC-V QEMU UART boot demo objects
./tools/qemu_uart_demo.sh arm64
./tools/qemu_uart_demo.sh riscv

# Show OS summary
./ditos info
```

## Roadmap

- [x] Repository scaffold & ecosystem conventions (`MIT OR Apache-2.0`)
- [x] Pure-Dit microkernel core (`os_core.dt`, `os_sched.dt`, `os_mem.dt`)
- [x] Universal HAL device profiles (`IoT`, `Mobile`, `Tablet`, `Desktop`, `Mini PC`)
- [x] Bounded capability-checked IPC bus (`os_ipc.dt`) & capability tokens (`os_cap.dt`)
- [x] Pure-Dit in-memory Virtual Filesystem quota table (`os_vfs.dt`)
- [x] Native AI Agent policy & token-budget runtime (`os_agent.dt`)
- [x] AI Agent IPC `v1` tool-calling protocol (`os_agent_proto.dt`, `docs/AGENT_PROTOCOL.md`)
- [x] AI Agent tool-calling dispatcher (`os_agent_dispatch.dt`)
- [x] Adaptive shell selector (`HeadlessCLI`, `DitNative`, `DitDesktop`)
- [x] Freestanding boot stubs (`ARM64`, `RISC-V`, `x86_64`) & pure-Dit UART boot demo (`boot/`)
- [x] Linux native test runner (`tools/test_linux.sh`) with **77/77** passing assertions
- [x] GitHub Actions CI workflow (`.github/workflows/ci.yml`)
- [ ] Full QEMU cross-linked ELF boot images (`arm64`, `riscv`, `x86_64`)
- [ ] AI Agent local SLM / remote LLM host adapter & live HUD bridge
- [ ] Hardware drivers & MMU/user-space isolation

## License

Licensed under either of:

- Apache License, Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE) or https://www.apache.org/licenses/LICENSE-2.0)
- MIT License ([LICENSE-MIT](LICENSE-MIT) or https://opensource.org/licenses/MIT)

at your option (`MIT OR Apache-2.0`).
