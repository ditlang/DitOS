# DitOS Multi-Architecture Support

DitOS core modules (`kernel/*.dt`, `src/**/*.dt`) are **100% architecture-independent**: they are written purely in Dit and compiled through LLVM IR (`ditc.ll` → `clang -ffreestanding -nostdlib`).

Only the tiny hardware bring-up layer (`boot/<arch>/`) is architecture-specific (reset vector, stack pointer, UART/timer MMIO addresses).

## Supported Targets (`./ditos build-all-arches`)

| Arch ID | Target | Triple | Width | Typical Device | Freestanding Object | Bootable ELF Stub |
| --- | --- | --- | --- | --- | --- | --- |
| `0` | `rv32im` / `rv32imc` | `riscv32-unknown-elf` | 32-bit | IoT / ESP32-C3/C6 / QEMU virt | Yes | Yes (`build/ditos-mvp-rv32.elf`, QEMU verified) |
| `1` | `rv64gc` | `riscv64-unknown-elf` | 64-bit | RISC-V SBC / Mini PC | Yes | Planned |
| `2` | `aarch64` | `aarch64-none-elf` | 64-bit | Mobile / Tablet / Apple Silicon / RPi | Yes | Yes (`build/ditos-mvp-arm64.elf`) |
| `3` | `thumbv7em` | `thumbv7em-none-eabihf` | 32-bit | STM32 / Wearables / IoT | Yes | Link with MCU vector table |
| `4` | `thumbv6m` | `thumbv6m-none-eabi` | 32-bit | RP2040 / Low-power IoT | Yes | Link with MCU vector table |
| `5` | `x86_64` | `x86_64-none-elf` | 64-bit | Desktop / Laptop / Mini PC | Yes | Yes (`build/ditos-mvp-x86_64.elf`) |
| `6` | `i686` | `i686-none-elf` | 32-bit | Legacy / Embedded x86 | Yes | Planned |

## Adding a New Architecture

1. Add a descriptor entry in `src/hal/os_arch.dt` (`f62` width, `f63` default HAL profile).
2. Add the LLVM triple to `tools/build_all_arches.sh`.
3. Add a minimal `boot/<arch>/mvp_start.S` + `boot/linker/<arch>.ld` calling pure-Dit `dit_f0..dit_f9`.
4. The entire kernel, VFS, scheduler, capability bus, UI bridge, and AI Agent runtime work unchanged.
