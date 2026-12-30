# Phase 3 — UI, Window Manager & SDF Font

Phase 3 adds two standalone, pure-Dit `no_std` UI/graphics modules under `src/ui/`:

- [`src/ui/os_wm.dt`](../src/ui/os_wm.dt) — window manager state, dock app launcher, position clamping, dirty-rect tracking, and frame-present gating (`f1..f5`).
- [`src/ui/os_sdf_font.dt`](../src/ui/os_sdf_font.dt) — fixed-point signed distance field (SDF) coverage, stroke, Porter-Duff integer alpha blending, and rounded-panel box distance helpers (`f1..f4`).

Both modules follow the standalone Dit ABI (`f1..f5`, max 4 `i32` parameters, zero heap/libc dependencies, no `%` operator, balanced `~` conditionals), so they compile directly with `ditc` + `dit_nostd.ll` for bare-metal targets (`riscv32`, `aarch64`, `x86_64`).

---

## 1. Window Manager (`src/ui/os_wm.dt`)

| ID | Signature | Description |
|---|---|---|
| `f1` | `wm_new(screen_w, screen_h) -> wm` | Allocates 6-slot state in `dit_mem`: `[0]=screen_w`, `[1]=screen_h`, `[2]=focused_app (1)`, `[3]=dirty (1)`, `[4]=dirty_w`, `[5]=dirty_h`. |
| `f2` | `wm_launch_app(wm, app_id) -> app_id` | Switches focused app (`1=Files`, `2=Term`, `3=Agent`, `4=Maps`, `5=Notes`, `6=Settings`), sets `dirty=1`, and expands dirty rect to the full screen. Out-of-range IDs leave focus unchanged. |
| `f3` | `wm_clamp_pos(coord, size, screen_max) -> coord` | Clamps window coordinates into `[0, max(0, screen_max - size)]`. |
| `f4` | `wm_mark_dirty(wm, w, h) -> 1` | Clamps dirty-rect dimensions to `[0, screen_w]` / `[0, screen_h]`, stores them in slots `[4..5]`, and sets `dirty=1`. |
| `f5` | `wm_present(wm) -> 0|1` | Consumes the dirty flag (`dirty=0`) and returns `1` if a frame flush is required, otherwise `0`. |

## 2. Fixed-Point SDF Font & Panel Math (`src/ui/os_sdf_font.dt`)

All distances are represented in milli-units (e.g. `1000 = 1.0 px`) so bare-metal targets need no FPU.

| ID | Signature | Description |
|---|---|---|
| `f1` | `sdf_alpha(dist_milli, edge_milli, smooth_milli) -> 0..255` | Linearly ramps signed distance across `[edge - smooth, edge + smooth]` into anti-aliased alpha coverage (`<=0` step if `smooth <= 0`). |
| `f2` | `sdf_stroke(dist_milli, half_width_milli) -> dist` | Computes unsigned stroke band distance `|dist| - half_width`. |
| `f3` | `sdf_gamma_blend(bg, fg, alpha) -> channel` | Clamps `alpha` to `0..255` and computes `(bg*(255-alpha) + fg*alpha) / 255`. |
| `f4` | `sdf_box_dist(px, py, half_w, half_h) -> dist` | Branch-light Manhattan/Chebyshev box SDF approximation (`max(dx, dy) + min(dx, dy)/2` at exterior corners, exact `max(dx, dy)` on edges/interior). |

---

## 3. Integration with `boot/riscv/gpu_start.S`

The bare-metal RISC-V VirtIO-GPU v2 + VirtIO-Input v2 driver in [`boot/riscv/gpu_start.S`](../boot/riscv/gpu_start.S) currently drives a 640×480 `B8G8R8A8_UNORM` framebuffer (`FB_BASE = 0x80300000`) with a single `dirty_flag`, `fb_blend_px`, `fb_glass_rect`, and `fb_char_aa`:

1. **Dirty-rect & present loop** — `event_loop` checks `dirty_flag`, clears it, runs `fb_render_dynamic`, and calls `gpu_transfer_and_flush`. Replacing the bare flag with `wm_new(640, 480)` (`f1`), `wm_mark_dirty` (`f4`), and `wm_present` (`f5`) bounds VirtIO-GPU `TRANSFER_TO_HOST_2D` and `RESOURCE_FLUSH` updates to the dirty extent instead of always flushing all 1.2 MB.
2. **Dock & app switching** — `on_click` hit-tests coordinates against fixed button bounds (`READ`, `SAFE`). Routing dock hits through `wm_launch_app` (`f2`) and clamping draggable window bounds via `wm_clamp_pos` (`f3`) enables multi-app switching (`Files`, `Term`, `Agent`, `Maps`, `Notes`, `Settings`) without off-screen clipping.
3. **Anti-aliased text & glass panels** — `fb_char_aa` and `fb_blend_px` perform per-channel integer alpha blending. `sdf_alpha` (`f1`), `sdf_stroke` (`f2`), and `sdf_gamma_blend` (`f3`) provide the pure-Dit coverage and Porter-Duff formulas, while `sdf_box_dist` (`f4`) provides `sqrt`-free rounded-panel distance math matching `fb_glass_rect`.

To link either module into a standalone RV32 image, follow the same pipeline as [`tools/build_gfx_riscv.sh`](../tools/build_gfx_riscv.sh): strip `#` comments, compile through `ditc`, prepend `dit_nostd.ll`, strip `!tbaa` metadata, and emit `riscv32-unknown-elf` object code with `clang -ffreestanding -nostdlib`.

---

## 4. Ecosystem Fit (`DitNative` / `DitDesktop` / `ditmotion`)

- **`src/ui/os_compositor.dt`** provides the lower-level layer tree (`os_layer_new`, style/pos/z, visibility), fixed-point spring physics (`os_spring_*`), and VSync frame-budget guard (`os_frame_budget_ok`).
- **`src/ui/os_wm.dt`** sits directly above `os_compositor.dt` to manage focused app lifecycle, screen-bounded window geometry, and dirty-rect flushing — matching the single-core state expected by **`DitDesktop`** (windowed Desktop/Mini PC shell) and **`DitNative`** (touch-first Mobile/Tablet dock & app switcher).
- **`src/ui/os_sdf_font.dt`** supplies deterministic, FPU-free SDF glyph and panel coverage shared across bare-metal `gpu_start.S`, **`DitNative`**, and **`DitDesktop`**.
- **`ditmotion`** spring animations drive position/radius/alpha updates into `os_compositor.dt` layers and mark dirty extents via `wm_mark_dirty`, ensuring frames flush through `wm_present` only while motion is active.
