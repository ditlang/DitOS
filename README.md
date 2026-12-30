# DitOS

An AI-native, bare-metal microkernel operating system written in **[Dit](https://github.com/ditlang/Dit)** — designed for **IoT**, **mobile**, **tablet**, **desktop**, and **mini PC** devices across **RISC-V**, **ARM64**, and **x86_64** (zero Linux, zero libc).

## Vision

- **One OS, every device**: Adaptive Hardware Abstraction Layer (`src/hal/os_hal.dt`) and shell selector (`src/shell/os_shell.dt`) scale cleanly from headless IoT devices to touch-first Mobile/Tablet shells (**[DitNative](https://github.com/ditlang/DitNative)**) and windowed Desktop/Mini PC environments (**[DitDesktop](https://github.com/ditlang/DitDesktop)**).
- **Written in Dit**: Core kernel state, scheduling, memory accounting, IPC gating, shell selection, and agent guardrails are pure `.dt` modules leveraging Dit's compact syntax and effect system.
- **Built-in AI Agent**: An AI agent runtime (`src/agent/os_agent.dt`) is a first-class OS subsystem — policy-guarded by execution mode (`off`/`assist`/`auto`), risk tier (`readonly`/`safe_write`/`system`), and hard token budgets over capability-checked IPC.

## Ecosystem

```text
ditlang/Dit          → Compiler & language (ARM64 bootstrap, LLVM IR, freestanding embedded)
ditlang/DitOS        → Universal AI-native microkernel OS
ditlang/DitShield    → Bare-metal security microkernel, honeypot & 9-language SDK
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

## Quickstart — Bare-Metal Zero-OS MVP (`v0.3.0-mvp`)

DitOS boots directly on bare-metal (**zero Linux, zero libc, zero external OS**) with standalone ELF images for **RISC-V (15 KB)**, **ARM64 (68 KB)**, and **x86_64 (7.2 KB)** powered by pure Dit ([kernel/ditos_mvp.dt](kernel/ditos_mvp.dt)):

```sh
# Build pure-Dit kernel across ALL 8 targets (rv32im, rv32imc, rv64gc, aarch64, thumbv7em, thumbv6m, x86_64, i686) + 3 ELFs
./ditos build-all-arches

# Boot interactively in QEMU (zero Linux, zero OS)
./ditos mvp-run
```

See [docs/MULTI_ARCH.md](docs/MULTI_ARCH.md) for the full architecture matrix and how to add a new CPU target.

Interactive commands inside bare-metal DitOS: `help`, `status`, `mem`, `tasks`, `ls`, `touch`, `sync`, `ui`, `infer <cmd>`, `agent status`, `agent read`, `agent write`, `agent sys`, `halt`.

### Modular Profile & Custom Feature Builder

Build **only the modules your device needs** (unused modules are excluded completely):

```sh
# List preset profiles & optional modules
./ditos profiles

# Build minimal preset per device class
./ditos build-profile iot rv32imc
./ditos build-profile server x86_64
./ditos build-profile mobile aarch64
./ditos build-profile desktop x86_64

# Or pick custom features explicitly
./ditos build-profile custom rv32imc --features vfs,agent_infer
```

### Other Commands

```sh
# Check pure-Dit modules
./ditos check

# Run deterministic 95/95 assertion suite (uses native Dit or Linux ditc.ll + clang)
./ditos test

# Run boot & AI agent dispatch simulation
./ditos sim

# Build freestanding boot_kernel.o via dit embedded (host|rv32imc|thumbv6m|thumbv7em)
./ditos build-boot host

# Show OS summary
./ditos info
```

## Roadmap

- [x] Repository scaffold & ecosystem conventions (`MIT OR Apache-2.0`)
- [x] Pure-Dit microkernel core (`os_core.dt`, `os_sched.dt`, `os_mem.dt`)
- [x] Universal HAL device profiles (`IoT`, `Mobile`, `Tablet`, `Desktop`, `Mini PC`)
- [x] Bounded capability-checked IPC bus (`os_ipc.dt`) & capability tokens (`os_cap.dt`)
- [x] Pure-Dit VFS (`os_vfs.dt`) & persistent block/flash superblock (`os_blk.dt`)
- [x] Native AI Agent policy, IPC `v1` protocol, dispatcher & **on-device intent inference** (`os_agent_infer.dt`)
- [x] Adaptive shell selector & **UI bridge** for `DitNative` / `DitDesktop` (`os_ui_bridge.dt`)
- [x] **Bare-metal zero-OS MVP (`v0.3.0-mvp`)**: CLINT timer IRQ + trap-frame context save/restore, VirtIO-blk hardware probe / flash fallback, and standalone ELFs for **RISC-V**, **ARM64**, and **x86_64**
- [x] Linux native test runner (`tools/test_linux.sh`) with **89/89** passing assertions
- [x] GitHub Actions CI workflow with automated QEMU VirtIO-blk + CLINT IRQ verification
- [x] VirtIO-GPU framebuffer + `virtio-input` + frosted-glass blur + AA font (`ditos-gfx-rv32.elf`)
- [x] Live RV32 images: `ditos-net-ip-rv32.elf`, `ditos-net-dns-rv32.elf`, `ditos-unified-rv32.elf`, `ditos-umode-rv32.elf`, `ditos-preempt-umode-rv32.elf`, `ditos-ditp-loader-rv32.elf`
- [x] 95 standalone pure-Dit mobile drivers (`src/drivers/mobile/`) + Phases 1–4 modules (`tools/test_phases.sh`)
- [ ] Full FAT/littlefs persistent filesystem & physical hardware bring-up
- [ ] On-device quantized SLM / remote LLM host bridge for full generative AI inference

## License

Licensed under either of:

- Apache License, Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE) or https://www.apache.org/licenses/LICENSE-2.0)
- MIT License ([LICENSE-MIT](LICENSE-MIT) or https://opensource.org/licenses/MIT)

at your option (`MIT OR Apache-2.0`).
