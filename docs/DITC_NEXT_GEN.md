# `ditc` Next-Gen Compiler Specification (DitOS Track)

This document specifies the next compiler upgrades required in `ditlang/Dit` (`compiler/ditc.dt` and `compiler/dit_nostd.ll`) to remove current `no_std` OS/user-space bottlenecks while preserving backward compatibility with existing `f1..fN` modules.

> **Scope:** Design specification only. Do not modify `ditlang/Dit` until the implementation PR lands alongside updated compiler bootstrap artifacts (`ditc.ll`, `src/dit.s`).

---

## 1. Current Baseline (Observed in `ditlang/Dit`)

In the current `compiler/ditc.dt` LLVM IR emitter:

- **Function ABI:** Calls (`c<id>`) emit a fixed 4-argument signature:
  `call i32 @dit_f<id>(i32 %p0, i32 %p1, i32 %p2, i32 %p3)` (zero-padding unused slots when arity `< 4`).
- **Arithmetic & logic ops:** Binary emission supports `+` (`add`), `-` (`sub`), `*` (`mul`), `/` (`sdiv`), `=` (`icmp eq`), `!` (`icmp ne`), `<` (`icmp slt`), `>` (`icmp sgt`), plus `?`-suffixed complex helpers (`dit_cadd`, `dit_csub`, `dit_cmul`, `dit_cdiv`). Modulo (`%`) and bitwise ops (`& | ^ << >>`) are not emitted natively.
- **Linking & packaging:** `ditc` compiles a single module to LLVM IR with no object-level symbol linking or DitOS `'DITP'` package output.

---

## 2. Upgrade A: Lift the `i32` Parameter ABI (`0..4` → `0..8`)

### Goal
Allow functions to accept `0..8` `i32` parameters (`%p0..%p7`) without packing arguments into scratch buffers or splitting state across extra calls.

### Specification
1. **Parameter slots:** Extend parameter parsing and locals mapping from `%p0..%p3` to `%p0..%p7`.
2. **Signature emission:** Emit exact declared arity instead of zero-padding to 4, *or* support an 8-arg fixed form during transition:
   - **Preferred (`--abi=exact`):** Match signature length to the declared `i...>` input list (0 to 8 `i32` params).
   - **Compat mode (`--abi=pad4`):** Default for legacy `no_std` callers expecting `i32 (i32, i32, i32, i32)` when arity `<= 4`.
3. **Call-site lowering (`c<id>`):**
   - Collect up to 8 argument expressions (`a0..a7`) from the caller's arity table.
   - Reject arity `> 8` at compile time with `ERROR: function arity exceeds max 8 params`.
   - Verify caller argument count matches callee signature under `--abi=exact`.
4. **Target calling convention fit:**
   - **RISC-V (RV32/RV64):** `a0..a7` hold all 8 arguments in registers (zero stack traffic).
   - **ARM64 (AArch64):** `x0..x7` hold all 8 arguments in registers (zero stack traffic).
   - **x86_64 SysV:** `rdi, rsi, rdx, rcx, r8, r9` hold args `0..5`; args `6..7` spill cleanly to the caller stack frame.
5. **Migration:** Existing DitOS modules (`f1..f5` with `<= 4` params) continue to compile unchanged.

---

## 3. Upgrade B: Native `%` (`srem`/`urem`) and Bitwise Ops (`& | ^ << >>`)

### Goal
Eliminate integer division/multiplication workarounds for modulo, bitmasking, packet parsing, CRC/checksums, and MMIO register manipulation.

### Token & LLVM IR Mapping

| Dit Op | Meaning | LLVM IR Emission | Notes |
| --- | --- | --- | --- |
| `%` | Signed remainder | `srem i32 %a, %b` | Default for signed `i32` |
| `%%` (or `u%`) | Unsigned remainder | `urem i32 %a, %b` | Optional alias; guards against negative wrap |
| `&` | Bitwise AND | `and i32 %a, %b` | Replaces `a - (a / b) * b` masking hacks |
| `\|` | Bitwise OR | `or i32 %a, %b` | Used for MMIO flag sets & `perm_mask` |
| `^` | Bitwise XOR | `xor i32 %a, %b` | Used for CRC/checksums & parity |
| `<<` | Shift left | `shl i32 %a, %b` | Mask shift count `b & 31` in safe mode |
| `>>` | Arithmetic shift right | `ashr i32 %a, %b` | Sign-preserving for `i32` |
| `>>>` | Logical shift right | `lshr i32 %a, %b` | Zero-fill for packed headers & masks |

### Safety & `no_std` Rules
- **Divide/remainder by zero:** On FPU-less / `no_std` targets (RP2040, ESP32-C3), trap or guard `% 0` consistently with `/` (`sdiv`).
- **Shift width:** Document shift amounts `>= 32` as masked (`& 31`) when `--safe-shifts` is enabled to avoid LLVM poison values.
- **No heap or libc:** Every new operator lowers directly to a single LLVM integer instruction (or soft-helper call only on RV32I/M0+ targets lacking hardware `M` extension).
- **Precedence:** Keep Dit's prefix expression evaluation model unchanged (no infix precedence table required).

---

## 4. Upgrade C: Object/Module Linking & `'DITP'` App Packaging

### Multi-Module Object Linking
1. **Emit `.ll` / `.o` per module:** Add `ditc --emit-obj <mod.dt> -o <mod.o> --target <triple>` (no implicit `main`).
2. **Symbol namespacing:** Export module functions as `@dit_<mod>_f<id>` (with optional `@dit_f<id>` alias for single-module legacy builds) to prevent symbol collisions when linking `os_app_pkg.dt`, `os_ai_quant.dt`, and user apps together.
3. **Import manifest / externs:** Allow `extern @<mod>_f<id> <sig>` declarations so `ditc` type-checks cross-module calls at compile time.
4. **Link step:** Use `lld` (`ld.lld`) or `clang --target=<triple> -nostdlib` with a per-profile linker script to produce the flat payload binary (`.bin`) or ELF slice consumed by the packager.

### `'DITP'` Binary Application Package Format (v1)

Matches [`src/pkg/os_app_pkg.dt`](../src/pkg/os_app_pkg.dt) (`magic = 1145656144` / `0x44495450` = ASCII `"DITP"`). All multi-byte integer fields except `magic` are **little-endian**.

Header size: **64 bytes** (fixed, naturally aligned for DMA/mmap):

| Offset | Size | Field | Type | Description |
| --- | --- | --- | --- | --- |
| `0x00` | 4 | `magic` | `[u8; 4]` | ASCII `"DITP"` (`0x44 0x49 0x54 0x50`, BE `u32` = `0x44495450` = `1145656144`) |
| `0x04` | 2 | `version` | `u16` LE | Package format/schema version (default `1`) |
| `0x06` | 2 | `flags` | `u16` LE | Reserved (`0`) |
| `0x08` | 4 | `perm_mask` | `u32` LE | Requested capability/permission bitmask (validated by `pkg_perm_ok`) |
| `0x0C` | 4 | `payload_len` | `u32` LE | Raw payload length in bytes |
| `0x10` | 4 | `crc32` | `u32` LE | IEEE 802.3 CRC32 over payload bytes |
| `0x14` | 8 | `sha256_trunc` | `[u8; 8]` | First 8 bytes of SHA-256 digest over payload bytes |
| `0x1C` | 4 | `reserved` | `u32` LE | Reserved (`0`) |
| `0x20` | 32 | `name` | `[u8; 32]` | UTF-8 app name, NUL-padded (max 31 bytes + NUL) |
| `0x40` | `N` | `payload` | `[u8; N]` | Raw linked app binary payload |

### Verification Flow
1. Host/CI packs artifacts via [`tools/ditos_mkpkg.sh`](../tools/ditos_mkpkg.sh):
   ```sh
   ./tools/ditos_mkpkg.sh pack hello build/hello.bin dist/hello.ditp --perms 0x03
   ./tools/ditos_mkpkg.sh verify dist/hello.ditp
   ```
2. On-target DitOS loader calls `src/pkg/os_app_pkg.dt` (`f1..f4`):
   - `f1` (`pkg_magic_ok`): confirms `0x44495450` (`"DITP"`).
   - `f2` (`pkg_perm_ok`): confirms `0 <= req_mask <= allowed_mask`.
   - `f3` (`pkg_size_ok`): confirms `code_kb + ram_kb <= max_ram_kb`.
   - `f4` (`pkg_verify`): confirms magic, `version >= min_ver`, and `checksum_ok == 1` (CRC32 + `sha256_trunc` match).

---

## 5. Acceptance Criteria for `ditlang/Dit` Implementation PR

- [ ] Test suite covers functions with `0, 1, 4, 6, 8` `i32` parameters across x86_64, ARM64, and RV64 targets.
- [ ] Unit tests verify `%`, `&`, `|`, `^`, `<<`, `>>`, and `>>>` on positive, zero, negative, and boundary (`-2147483648`, `2147483647`) values.
- [ ] Two-module link test (`mod_a.dt` + `mod_b.dt`) emits a single flat binary without symbol collisions.
- [ ] Packed output passes `./tools/ditos_mkpkg.sh verify` and `os_app_pkg.dt` (`f1..f4`) checks.
- [ ] Bootstrapped `compiler/ditc.ll` and `src/dit.s` rebuild cleanly and remain `no_std`-compatible.
