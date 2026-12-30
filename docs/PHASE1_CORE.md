# DitOS Phase 1 — Kernel & Storage Core

This document records the Phase 1 pure-Dit `no_std` kernel/storage modules, concrete compiler limits observed from the self-hosted Dit compiler (`Dit/compiler/ditc.ll` and `Dit/compiler/ditc.dt`), a targeted compiler upgrade plan, and the unified VirtIO (`blk` / `gpu` / `input`) device architecture.

## 1. Phase 1 Modules (Standalone ABI `f1..f5`)

Both modules are pure-Dit `no_std`, use `#` comments only, stay within the 4-parameter ABI, avoid the `%` operator (using `- a * / a b b` for modulo), and keep all `~` branches balanced:

- **`src/kernel/os_mmu_hw.dt`** — Sv32/Sv39 PTE & syscall ABI validator:
  - `f1` `pte_pack(ppn, flags)`: packs `ppn * 1024 + (flags mod 1024)` (clamps negative `flags` to `0`).
  - `f2` `pte_valid(pte)`: returns `1` if bit 0 (`V`) is set and `pte >= 0`, else `0`.
  - `f3` `pte_check_perm(flags, req_mask)`: verifies `V=1` and each requested bit in `{R=2, W=4, X=8, U=16}` using pure integer math.
  - `f4` `va_to_vpn(va, page_size)`: returns `va / page_size`, or `-1` for `page_size < 1` or `va < 0`.
  - `f5` `syscall_allowed(syscall_id, ring_mode)`: enforces `ring_mode` (`0=user`, `1=kernel`), blocking kernel-only syscalls (`>= 100`) from user mode and rejecting negative IDs or invalid modes.

- **`src/fs/os_fs_journal.dt`** — Journaling filesystem descriptor:
  - 6-slot descriptor layout: `[0]=max_inodes`, `[1]=used_inodes`, `[2]=max_blocks`, `[3]=used_blocks`, `[4]=journal_seq`, `[5]=dirty_tx`.
  - `f1` `jfs_new(max_inodes, max_blocks)`: allocates and zero-initializes the 6-slot header (negative limits clamped to `0`).
  - `f2` `jfs_tx_begin(fs)`: increments `journal_seq`, sets `dirty_tx=1`, returns new `journal_seq`.
  - `f3` `jfs_alloc_inode(fs, blocks_needed)`: allocates 1 inode and `blocks_needed` if `dirty_tx==1` and within inode/block bounds; returns `1` on success, `0` otherwise.
  - `f4` `jfs_tx_commit(fs)`: clears `dirty_tx=0` and returns `journal_seq`.
  - `f5` `jfs_needs_replay(fs)`: returns `1` if `dirty_tx==1` (crash recovery required), else `0`.

## 2. Observed `ditc` Compiler Limits

From read-only inspection of `/home/antigravity/ditlang/Dit/compiler/ditc.ll` (30,157 lines, 871,525 bytes) and its source `Dit/compiler/ditc.dt`:

| Area | Observed Limit | Source Reference |
| --- | --- | --- |
| Function signature/arity table | **256 entries** (`f0..f255`) initialized to `2` via `H#256` | `ditc.dt` (`f0`), lowered in `ditc.ll` |
| Parameters per Dit function | **Fixed 4 `i32` params** (`%p0..%p3`) | `ditc.ll:599` (`define i32 @dit_f0(i32 %p0, i32 %p1, i32 %p2, i32 %p3)`) |
| Local slots per function | **32 `i32` allocas** (`%s0..%s31`) | `ditc.ll:601-635+` (`%s0`..`%s31`) |
| Source input buffer | **65,536 bytes** (`D#65536`) | `ditc.dt` (`f0`) |
| Global handle table | **16 `ptr` slots** (`@dit_h`) | `ditc.ll:4` (`[16 x ptr]`) |
| FFI argument buffer | **6 `i64` slots** (`@dit_fa`) | `ditc.ll:5` (`[6 x i64]`) |

*(Note: `ditc.ll` itself defines `@dit_f0` through `@dit_f11` — 12 compiler functions.)*

## 3. Compiler Upgrade Plan

1. **Expand function ID table (`256 -> 1024+`)**: Replace the hardcoded `H#256` initialization loop in `ditc.dt` `f0` with a configurable limit (or dynamic table growth) so multi-subsystem DitOS kernel builds no longer need standalone `f1..f5` modules to avoid collisions.
2. **Lift the 4-parameter ABI**: Support `0..8` parameters per function (matching standard register-passing conventions on RV64/ARM64/x86-64) or emit typed struct-pointer packs for calls needing more than 4 arguments, avoiding manual heap-descriptor packing for hot kernel paths.
3. **Add native `%` (signed/unsigned remainder) or `srem`/`urem` opcode**: Eliminates verbose `- a * / a b b` sequences across bit-masking and ring-buffer indexing code.
4. **Raise source buffer & handle limits**: Bump `D#65536` to `>= 256 KiB` (or stream line-by-line) and expand `@dit_h` beyond 16 slots to support linked kernel + driver modules in a single translation unit.
5. **Preserve `no_std` bootstrap self-hosting**: Stage each limit bump behind a single rebuild of `ditc.dt -> ditc.ll` and verify Phase 1 standalone ABI modules continue to compile cleanly.

## 4. Unified VirtIO Architecture (`virtio-blk` / `virtio-gpu` / `virtio-input`)

All three VirtIO device classes share one split virtqueue transport state machine (`src/drivers/os_virtq.dt`, `f91..f95`) layered beneath device-specific command rings:

```text
+-------------------------------------------------------------------+
|                      DitOS Kernel / Shell                         |
|   os_fs_journal.dt (TX/log)  |  os_compositor.dt  |  os_ui_bridge |
+------------------------------+--------------------+---------------+
|   os_blk_drv.dt (f163..f167) |  virtio-gpu ring   | virtio_input  |
|   (LBA bounds, RO, flush)    |  (scanout/flush)   | (f1..f4, evts)|
+------------------------------+--------------------+---------------+
|         Shared Split Virtqueue Transport (os_virtq.dt)            |
|      queue_size | avail_idx | used_idx | dropped | completed      |
+-------------------------------------------------------------------+
|              MMIO Bind & DMA / IRQ HAL (os_mmio_bind)             |
|        Sv32/Sv39 PTE & ring checks (os_mmu_hw.dt f1..f5)          |
+-------------------------------------------------------------------+
```

- **Shared queue contract (`os_virtq.dt`)**: Every device allocates a 5-slot ring descriptor (`[0]=queue_size, [1]=avail_idx, [2]=used_idx, [3]=dropped, [4]=completed`). Producers call `os_vq_submit` (`f93`); completion IRQs/polling call `os_vq_complete` (`f94`).
- **`virtio-blk`**: Pairs `os_blk_drv.dt` (bounds, read-only guard, flush counters) with `os_fs_journal.dt` so journal writes commit (`jfs_tx_commit`) only after descriptor completion (`os_vq_complete`) and optional flush (`os_blkd_flush`). On reboot, `jfs_needs_replay` triggers log replay before mounting writable.
- **`virtio-gpu`**: Uses a dedicated control/command virtqueue to submit framebuffer scanout/flush requests from `src/ui/os_compositor.dt`, gating DMA buffer mappings through `os_mmu_hw.dt` (`pte_valid`, `pte_check_perm`).
- **`virtio-input`**: Uses `src/drivers/mobile/input/virtio_input.dt` (`f1..f4`, expected HW ID `4640`, clamped event codes `[0..4095]`) backed by an event virtqueue whose completed entries wake the compositor/shell bridge.
