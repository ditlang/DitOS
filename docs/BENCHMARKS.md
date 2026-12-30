# DitOS Benchmarks vs Competitors (by Category)

All **DitOS `v0.3.0-mvp`** numbers below are freshly measured by running [`./tools/bench_ditos.sh`](../tools/bench_ditos.sh) on this VM. Competitor numbers are from public documentation, papers, and vendor guides (linked below).

> **Important apples-to-apples note:** DitOS `v0.3.0-mvp` is currently an **alpha/MVP** bare-metal kernel (CLINT timer IRQ, trap-frame save/restore, UART shell, VFS/superblock checksum, VirtIO-blk/net probe, UI bridge state, and AI agent guard/intent classifier). It does **not** yet include full production drivers, MMU/user-space isolation, SMP, or a full TCP/IP stack. As those subsystems are added, DitOS footprint will grow.

---

## 1. IoT / MCU Category

| OS | Flash / `.text` (minimal) | RAM / `.bss` (minimal) | Total Minimal | Notes |
| --- | --- | --- | --- | --- |
| **DitOS `iot` (`rv32imc`)** | **`1,474 B`** | **`1,032 B`** (`256` slots) | **`2,506 B`** | 7 pure-Dit modules (`core,sched,mem,hal,arch,cap,blk`); no drivers/net stack |
| **DitOS MVP ELF (`rv32`)** | **`8,924 B`** file (`4,420 B` text) | **`1,024 B`** bss (+ `4 KB` stack) | **`5,444 B`** text+bss | Bootable bare-metal QEMU image with interactive shell, IRQ, VFS, AI infer |
| **FreeRTOS** (Cortex-M4) | ~5–10 KB (typical ~9 KB) | ~2 KB (+ task stacks) | ~11 KB | Production RTOS, mature MCU drivers |
| **Zephyr RTOS** | ~18–20 KB (kernel only) | ~2–4 KB | ~22 KB | Production RTOS, built-in BLE & net stack |

## 2. Server / Cloud / Unikernel Category

| OS | Code / Image Size | Minimal RAM | Boot Time | Notes |
| --- | --- | --- | --- | --- |
| **DitOS `server` (`x86_64`)** | **`1,875 B`** text | **`4,104 B`** bss | **`98.7 ms` avg** (QEMU `rv32` + 11 cmds + halt, min `74.7 ms`) | Headless profile (`9` modules); VirtIO-net/blk probe only, no TCP/IP yet |
| **DitOS MVP ELF (`x86_64`)** | **`5,048 B`** file (`481 B` text) | **`1,024 B`** bss | — | Bare-metal boot stub + COM1 banner (`--gc-sections --strip-all`) |
| **Unikraft** | ~1 MB (with app: nginx/SQLite/Redis) | < 10 MB | ~3–40 ms total (~1 ms above VMM) | Production/research unikernel, 1.7–2.7× vs Linux guest in paper |
| **Embedded Linux** | Tens of MB+ (`~22.7M` SLOC total) | Tens of MB+ | ~1.85–4.9 s (ARM board guides) | Full POSIX, drivers, networking, container ecosystem |

## 3. Microkernel Category

| OS | Kernel Scope | Footprint / Size | Notes |
| --- | --- | --- | --- |
| **DitOS `v0.3.0-mvp`** | Pure-Dit microkernel MVP | `3.1–11.2 KB` (unstripped `.o`), `1.5–11.6 KB` text+bss | Multi-arch (8 LLVM targets), AI-native policy/budget guard |
| **seL4** | Formally verified microkernel | ~9–18k SLOC TCB | Production/safety-critical; requires MMU; reference IPC latency |
| **Redox OS** | Unix-like microkernel (Rust) | Larger (desktop/VM oriented) | Active community, userspace drivers, Cargo/Rust & NVMe support |

## 4. Mobile / Tablet / Desktop / Mini PC Category

| OS | DitOS Profile Measured | Text | `.bss` RAM | Total (text+bss) | File Size |
| --- | --- | --- | --- | --- | --- |
| **DitOS `mobile` (`aarch64`)** | 14 modules (`+ui,agent`) | `3,540 B` | `4,104 B` | **`7,644 B`** | `ditos_mobile_aarch64.o` |
| **DitOS MVP ELF (`arm64`)** | Bare-metal stub | `452 B` | `1,024 B` | **`1,476 B`** | `66,456 B` (64 KB ELF page align) |
| **DitOS `desktop` (`x86_64`)** | 15 modules (`+agent_infer`) | `3,368 B` | `8,200 B` | **`11,568 B`** | `ditos_desktop_x86_64.o` |

*(For Mobile/Desktop, full OSes like Android, iOS, Windows, macOS, and desktop Linux require gigabytes of storage & RAM because they ship GPU compositors, browsers, full driver stacks, and app runtimes. DitOS targets the same role using `DitNative` / `DitDesktop` on top of a much smaller core.)*

---

## Reproducible Local Timing (`./tools/bench_ditos.sh`)

```text
Live QEMU Boot + 11 Commands + Halt (5 runs, RV32 bare-metal, incl. QEMU startup):
  run 1: 144.6 ms
  run 2:  94.5 ms
  run 3: 100.5 ms
  run 4:  74.7 ms
  run 5:  79.3 ms
  avg:    98.7 ms (min 74.7 ms, max 144.6 ms)

Pure-Dit Host Test Suite (build/flat_test, 95/95 assertions):
  2.33 ms
```

## Sources

- FreeRTOS vs Zephyr: [Hubble](https://hubble.com/community/comparisons/zephyr-vs-freertos-for-iot-in-2026-memory-footprint-ecosystem-and-devex-compared/), [Ezurio](https://www.ezurio.com/resources/blog/zephyr-rtos-vs-freertos-a-comprehensive-comparison-for-iot-and-embedded-systems), [PQ Angels Tech](https://pqangelstech.com/blogs/freertos-vs-zephyr-vs-embedded-linux/)
- Unikraft: [arXiv:2104.12721](https://arxiv.org/abs/2104.12721)
- seL4: [seL4 Comparison](https://sel4.systems/About/comparison.html), [MDPI study](https://www.mdpi.com/2079-9292/11/24/4201)
- Embedded Linux boot time: [Toradex](https://www.toradex.com/blog/embedded-linux-boot-time-optimization), [TI RT-Linux Guide](https://software-dl.ti.com/processor-sdk-linux/esd/AM64X/08_04_01_04/exports/docs/devices/AM64X/RT_Linux_Performance_Guide.html)
