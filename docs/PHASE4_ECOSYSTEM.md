# DitOS Phase 4 Ecosystem: Quantized AI, App SDK & Physical Hardware Bring-Up

This document tracks the Phase 4 ecosystem additions and provides a practical, honest bring-up checklist for moving DitOS from QEMU emulation toward real silicon.

> **Status note:** As of this document, **no physical board is `silicon-certified`**. All existing status labels in [`profiles/board_bindings.manifest`](../profiles/board_bindings.manifest) remain unchanged until real hardware lab evidence is recorded.

## 1. Phase 4 Software Modules Added

- **Quantized AI & 120Hz UI guard:** [`src/agent/os_ai_quant.dt`](../src/agent/os_ai_quant.dt) (`f1..f5`, standalone `no_std` ABI, zero FPU, no `%` operator)
  - `f1` (`q_clamp_i8`): clamps signed integer values to INT8 `[-128, 127]`.
  - `f2` (`q_dot2`): 2-lane INT8 dot-product step clamped safely to `[-128, 127]`.
  - `f3` (`q_relu`): ReLU activation (`max(0, v)`).
  - `f4` (`q_dequant`): fixed-point dequantization `(q_val * scale_milli) / 1000`.
  - `f5` (`ai_budget_ok`): allows background AI only when `ui_priority <= 0`, `est_us >= 0`, `frame_free_us >= 1`, and `est_us <= frame_free_us` (protects 120Hz UI frames / 8333 us budget).
- **App package validator:** [`src/pkg/os_app_pkg.dt`](../src/pkg/os_app_pkg.dt) (`f1..f4`, standalone `no_std` ABI)
  - `f1` (`pkg_magic_ok`): verifies DitOS package magic `1145656144` (`'DITP'` / `0x44495450`).
  - `f2` (`pkg_perm_ok`): verifies `0 <= req_mask <= allowed_mask`.
  - `f3` (`pkg_size_ok`): verifies `code_kb >= 0`, `ram_kb >= 0`, `max_ram_kb >= 1`, and `code_kb + ram_kb <= max_ram_kb`.
  - `f4` (`pkg_verify`): verifies magic, `ver >= min_ver`, and `checksum_ok == 1`.

---

## 2. Physical Hardware Bring-Up Checklists

### A. IoT Targets: RP2040 (Cortex-M0+) & ESP32-C3 (RV32IMC)

These boards are constrained, FPU-less microcontrollers matching the `iot` profile (`no_std`, integer-only math).

#### RP2040 (ARM Cortex-M0+, Dual-Core)
- [ ] **Toolchain & flash path:** `arm-none-eabi-objcopy` / `elf2uf2` or `picotool` verified on a real RP2040 board (USB BOOTSEL UF2 or SWD).
- [ ] **Clocks & reset:** confirm XOSC/PLL setup and valid 256-byte stage-2 boot block (CRC32) before jumping to DitOS entry.
- [ ] **Serial console:** bring up PL011 UART0 (`GPIO0`/`GPIO1`) at `115200 8N1` and capture live boot banner over USB-UART adapter.
- [ ] **Timer & tick:** validate SysTick / RP2040 hardware timer IRQ firing at expected interval without drift or lockup.
- [ ] **Memory budget:** verify `.text`, `.rodata`, `.data`, `.bss`, and stack fit cleanly inside 264 KB SRAM / flash partition; run `pkg_size_ok` against real RAM limits.
- [ ] **Quantized AI smoke test:** execute `q_clamp_i8`, `q_dot2`, `q_relu`, `q_dequant`, and `ai_budget_ok` with zero FPU instructions emitted in disassembly.
- [ ] **Soak test:** run 10,000+ loop iterations without HardFault, watchdog reset, or stack canary corruption.

#### ESP32-C3 (RISC-V RV32IMC)
- [ ] **Toolchain & flash path:** verify `esptool.py` (or JTAG/OpenOCD) flashes the RV32IMC binary to the target board and boots via ROM bootloader.
- [ ] **Watchdog & clocks:** disable or feed RTC/TG0 watchdogs during early bring-up; verify CPU clock frequency.
- [ ] **Serial console:** bring up UART0 / USB Serial/JTAG at `115200 8N1` and confirm deterministic boot log output.
- [ ] **Timer & interrupt controller:** map ESP32-C3 interrupt matrix and SYSTIMER IRQ; verify periodic tick handling.
- [ ] **Memory budget:** confirm static allocation fits within usable internal SRAM (~400 KB minus ROM/bootloader reservations).
- [ ] **Quantized AI smoke test:** confirm RV32IMC ELF contains no F/D floating-point opcodes and passes `os_ai_quant.dt` unit checks on-device.
- [ ] **Wireless caveat:** Wi-Fi/BLE require Espressif proprietary blobs/PHY libs; keep them explicitly marked as `vendor-blob-missing` / `template-only` until integrated and tested.

---

### B. SBC / Desktop-Class Targets: VisionFive 2 (RV64GC) & Raspberry Pi (ARM64)

#### StarFive VisionFive 2 (RISC-V 64 / JH7110)
- [ ] **Bootloader handoff:** boot via U-Boot / OpenSBI (M-mode → S-mode) over serial console; record exact U-Boot & OpenSBI versions and DTB hash.
- [ ] **DTB / MMIO mapping:** confirm real JH7110 MMIO base addresses, sizes, and IRQ numbers from the board DTS (do not reuse QEMU `virt` addresses).
- [ ] **UART console:** confirm DW8250 / NS16550-compatible UART output at `115200 8N1` with live TX and RX echo.
- [ ] **Timer & PLIC:** verify S-mode timer via SBI / CLINT and external IRQ routing through PLIC.
- [ ] **Cache & DMA coherency:** verify clean/invalidate discipline before enabling SD/eMMC/NVMe or Ethernet DMA.
- [ ] **App package & AI checks:** validate `os_app_pkg.dt` (`DITP` magic, permissions, RAM budget, version/checksum) and `os_ai_quant.dt` latency under real clock speeds.

#### Raspberry Pi 4 / 5 (ARM64 / Cortex-A72 / A76)
- [ ] **Bootloader handoff:** confirm firmware (`start4.elf` / RPi 5 bootloader) loads `kernel8.img` / `kernel_2712.img` in EL2 or EL1 as expected; record `config.txt` and firmware revision.
- [ ] **DTB / MMIO mapping:** verify SoC peripheral base (BCM2711 vs BCM2712 / RP1 southbridge) directly from the matching DTS.
- [ ] **UART console:** verify PL011 UART output (and RX) on real pins/adapter at `115200 8N1`.
- [ ] **GIC & Generic Timer:** confirm GICv2/v3 interrupt delivery and `CNTP`/`CNTV` timer IRQ on physical silicon.
- [ ] **Display / frame pacing (if applicable):** measure actual frame slack and verify `ai_budget_ok` rejects background AI whenever `ui_priority > 0` or slack is exhausted.
- [ ] **Vendor firmware caveat:** GPU/Wi-Fi/BT firmware blobs are proprietary and not bundled in DitOS; record exact redistributable status separately.

---

## 3. Graduating `profiles/board_bindings.manifest` Honestly

Entries in [`profiles/board_bindings.manifest`](../profiles/board_bindings.manifest) use four certification tiers:

| Status | Meaning | Required Evidence |
| --- | --- | --- |
| `template-only` | Placeholder MMIO/IRQ template; not verified in emulation or silicon | Initial entry only |
| `boot-stub-only` | Reset/boot stub compiles cleanly; runtime IRQ/MMIO not live-verified | Reproducible build log |
| `qemu-verified` | Live-booted and exercised in QEMU emulation (no physical silicon yet) | Captured QEMU serial log + command line |
| `silicon-certified` | Verified on **real physical hardware** for that exact board revision | All gates below |

### Requirements to Graduate an Entry to `silicon-certified`

Do **not** change an entry to `silicon-certified` unless **every** gate below is met and committed/linked as reproducible evidence:

1. **Exact hardware identification:** board name, PCB revision, SoC stepping, bootloader/firmware version, and DTS file hash.
2. **Real MMIO/IRQ values:** verified `mmio_base`, `mmio_size`, and `irq` from the board datasheet/DTS (no `0x00000000` placeholders).
3. **Captured physical serial log:** raw UART log from a cold power-on boot showing the DitOS banner, driver probe, and IRQ tick proof (not a QEMU log).
4. **Functional stress test:** documented repeatable test run (e.g., UART TX/RX, timer drift check, storage/net I/O if applicable, and `os_ai_quant`/`os_app_pkg` self-checks) with pass/fail output and duration.
5. **Negative / failure-mode check:** confirm out-of-bounds MMIO, bad package magic, insufficient permission mask, and exhausted frame budget are cleanly rejected.
6. **Honest firmware accounting:** if a peripheral depends on an external vendor blob, set `fw_required=yes` and record the exact `fw_status` rather than implying pure open-source bring-up.
7. **Independent repeatability:** at least one other engineer/tester can reproduce the boot and test log from the tagged commit using documented steps.
