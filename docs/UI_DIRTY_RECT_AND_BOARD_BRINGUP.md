# DitOS UI Dirty-Rect / Dock Integration & Physical Board Bring-Up Guide

Concise engineering guide for:
1. Wiring [`src/ui/os_wm.dt`](../src/ui/os_wm.dt) dirty-rect flushing and Dock app switching into [`boot/riscv/gpu_start.S`](../boot/riscv/gpu_start.S).
2. Generating real TTF/OTF → SDF/MSDF font atlases compatible with [`src/ui/os_sdf_font.dt`](../src/ui/os_sdf_font.dt) and [`DitNative/src/sdf.dt`](../../DitNative/src/sdf.dt).
3. Generating minimal Device-Tree Source (`.dts`) skeletons with [`tools/gen_board_dts.sh`](../tools/gen_board_dts.sh) and flashing/booting physical **RP2040**, **ESP32-C3**, **StarFive VisionFive 2**, and **Raspberry Pi 4/5** hardware.

---

## 1. Integrating `os_wm.dt` Dirty-Rect Flush & Dock Switching into `gpu_start.S`

### 1.1 Link `os_wm.dt` alongside `ditos_gfx.dt`

Because `src/ui/os_wm.dt` uses the standalone `f1..f5` ABI, rename its entrypoints (`f1`→`f50` .. `f5`→`f54`) or compile it to a separate LLVM IR module with prefixed symbols (`wm_f1..wm_f5`) before passing it to `ld.lld` in [`tools/build_gfx_riscv.sh`](../tools/build_gfx_riscv.sh):

```bash
grep -vE '^\s*(#|$)' src/ui/os_wm.dt \
  | sed -E 's/^f([1-5]) /f5\1 /' \
  | "$DITC" > build/os_wm_raw.ll
# Strip !tbaa metadata and append @dit_f51..@dit_f55 into ditos_gfx_nostd.ll
```

| `os_wm.dt` Function | State / Signature | Role in `gpu_start.S` |
|---|---|---|
| `f1` (`wm_new`) | `(screen_w, screen_h) -> wm` | Allocate 6-slot state in `_start` with `(FB_W, FB_H) = (640, 480)`. |
| `f2` (`wm_launch_app`) | `(wm, app_id) -> app_id` | Switch active app (`1=Files, 2=Term, 3=Agent, 4=Maps, 5=Notes, 6=Settings`) and set `dirty=1`. |
| `f3` (`wm_clamp_pos`) | `(coord, size, screen_max) -> coord` | Clamp dragged window origin inside `[0, screen_max - size]`. |
| `f4` (`wm_mark_dirty`) | `(wm, w, h) -> 1` | Record clamped dirty-rect extent `[4]=dirty_w, [5]=dirty_h` and set `dirty=1`. |
| `f5` (`wm_present`) | `(wm) -> 0|1` | Consume `dirty` flag; return `1` only if a frame flush is needed. |

State layout inside `dit_mem`: `[0]=screen_w`, `[1]=screen_h`, `[2]=focused_app`, `[3]=dirty`, `[4]=dirty_w`, `[5]=dirty_h`.

### 1.2 Replace full-screen `gpu_transfer_and_flush` with dirty-rect flush

Currently [`gpu_start.S`](../boot/riscv/gpu_start.S) checks a single `dirty_flag` word in `event_loop` (lines 124–133), redraws the entire frame via `fb_render_dynamic` → `fb_render_full`, and flushes all `640×480` (`1,228,800` bytes) in `gpu_transfer_and_flush` (lines 264–278).

To wire dirty-rect flushing:

1. Store the `wm` handle in `.data` (`wm_ptr: .word 0`) initialized in `_start`:
   ```asm
   li a0, FB_W
   li a1, FB_H
   call wm_new            /* dit_f51 */
   la t0, wm_ptr
   sw a0, 0(t0)
   ```
2. Add a rect-parameterized flush helper `gpu_flush_rect(mmio, x, y, w, h)` using the VirtIO-GPU 2D command layout already used in `gpu_transfer_and_flush`:
   - `GPU_CMD_TRANSFER_HOST` (`0x0105`): `rect.x` at `CMD_BUF+24`, `rect.y` at `+28`, `rect.w` at `+32`, `rect.h` at `+36`, `offset` (`(y * FB_W + x) * 4`) at `+40`, `resource_id = 1` at `+48` (length `56`).
   - `GPU_CMD_RES_FLUSH` (`0x0104`): `rect.x` at `CMD_BUF+24`, `rect.y` at `+28`, `rect.w` at `+32`, `rect.h` at `+36`, `resource_id = 1` at `+40` (length `48`).
3. Gate `event_loop` on `wm_present`:
   ```asm
   la t0, wm_ptr
   lw a0, 0(t0)
   call wm_present        /* returns 1 iff dirty was set; clears dirty=0 */
   beqz a0, event_loop
   /* Read dirty_x/dirty_y (tracked in .data) and dirty_w/dirty_h (slots 4..5) */
   call fb_render_dirty   /* re-composite only affected region + cursor */
   la t0, gpu_mmio; lw a0, 0(t0)
   mv a1, s0; mv a2, s1; mv a3, s2; mv a4, s3
   call gpu_flush_rect
   ```
4. Mark targeted dirty rects instead of `dirty_flag = 1`:
   - Cursor movement (`on_abs`): old + new cursor bounding box (`16×16` union).
   - Terminal keystrokes (`term_push_char`): text pane (`x=28, y=48, w=384, h=324`).
   - `READ`/`SAFE` buttons (`on_click`): HUD + terminal status strip.
   - Dock app switch (`on_click` below): full desktop (`0, 0, 640, 480`).

### 1.3 Wire Dock hit-testing & app switching in `on_click`

In [`fb_render_full`](../boot/riscv/gpu_start.S) (lines 942–956), the floating Dock sits at `x=146..494, y=392..456` with six `42×42` squircle icons at `y=404..446` spaced by a `54 px` stride:

| `app_id` | Icon | Label | X range | Y range |
|---:|:---:|---|---|---|
| `1` | `F` | Files | `164..206` | `404..446` |
| `2` | `T` | Term | `218..260` | `404..446` |
| `3` | `A` | Agent | `272..314` | `404..446` |
| `4` | `M` | Maps | `326..368` | `404..446` |
| `5` | `N` | Notes | `380..422` | `404..446` |
| `6` | `S` | Settings | `434..476` | `404..446` |

Add a `chk_dock` branch in `on_click` (after `chk_safe`):

```asm
chk_dock:
    li t3, 404; blt t2, t3, he_done
    li t3, 446; bgt t2, t3, he_done
    li t3, 164; blt t1, t3, he_done
    sub t4, t1, t3          /* dx = cursor_x - 164 */
    /* Compute slot = dx / 54, local_x = dx - slot * 54 */
    li t5, 54
    divu t6, t4, t5
    li t3, 6; bgeu t6, t3, he_done
    mul t5, t6, t5
    sub t4, t4, t5
    li t3, 42; bgeu t4, t3, he_done  /* click fell in 12px gap */
    addi a1, t6, 1          /* app_id in 1..6 */
    la t0, wm_ptr; lw a0, 0(t0)
    call wm_launch_app      /* updates focused_app & sets dirty=1 */
    j he_done
```

Inside `fb_render_full`, read `focused_app` (slot `[2]` of `wm_ptr`) to swap the active window title/body content and highlight the matching Dock icon border (`0xFF38BDF8` active vs. default border). When dragging windows, clamp `(win_x, win_y)` via `wm_clamp_pos(coord, size, screen_max)`.

---

## 2. True TTF/OTF → SDF / MSDF Font Atlas Workflow

[`gpu_start.S`](../boot/riscv/gpu_start.S) currently renders supersampled bitmap glyphs from `font5x7.S` via `fb_char_aa`. To upgrade to crisp, resolution-independent **SDF** or **MSDF** text using pure-Dit integer math (zero FPU required), combine an offline atlas generator with [`src/ui/os_sdf_font.dt`](../src/ui/os_sdf_font.dt) and [`DitNative/src/sdf.dt`](../../DitNative/src/sdf.dt).

### 2.1 Choose atlas format

- **Single-channel SDF (8-bit/texel)**: smallest footprint for MCU/bare-metal ROM (`DitOS` RV32 / RP2040 / ESP32-C3). Maps directly into `os_sdf_font.dt` `f1` (`sdf_alpha`).
- **3-channel MSDF (24-bit RGB/texel)**: preserves sharp corners on Latin/CJK/UI glyphs at small sizes (`DitNative` / `DitDesktop`). Reconstruct signed distance in integer math as `median(r, g, b)` before passing to `sdf_alpha` or `DitNative/src/sdf.dt` `f141` (`sdf_cov`).

### 2.2 Generate the atlas offline

Using [`msdf-atlas-gen`](https://github.com/Chlumsky/msdf-atlas-gen) (recommended) on a host machine:

```bash
# Single-channel SDF (bare-metal DitOS: ASCII 32..126, 32px glyph cells, 4px spread)
msdf-atlas-gen \
  -font Inter-Regular.ttf \
  -type sdf \
  -size 32 -pxrange 4 \
  -charset ascii.txt \
  -imageout build/font_sdf.png \
  -json build/font_sdf.json

# Multi-channel MSDF (DitNative / DitDesktop: sharp corners)
msdf-atlas-gen \
  -font Inter-Regular.ttf \
  -type msdf \
  -size 32 -pxrange 4 \
  -charset ascii.txt \
  -imageout build/font_msdf.png \
  -json build/font_msdf.json
```

Alternative if `msdf-atlas-gen` is unavailable: `fontbm` or Python (`freetype-py` + `scipy.ndimage.distance_transform_edt`) computing `d = dist_inside - dist_outside`, normalized to `0..255` with `128 = edge`.

### 2.3 Pack to bare-metal `.S` / `.rodata` tables

Convert the generated PNG + JSON metrics into a compact 8-bit raw bitmap and fixed-point metric table (scaled in milli-units for `os_sdf_font.dt` or `×16` pixels for `DitNative/src/sdf.dt`):

```text
glyph_atlas_px:  u8[atlas_w * atlas_h]   ; 0..255 (128 == signed distance 0.0)
glyph_metrics:   struct {
    u16 u0, v0, w, h;                    ; atlas sub-rect in texels
    i16 bearing_x_milli, bearing_y_milli;
    u16 advance_milli;
}[95]                                    ; ASCII 32..126
```

### 2.4 Runtime evaluation (zero-float)

Convert each sampled texel `t` (`0..255`, where `128` is the contour edge) to signed distance and alpha coverage:

- **In `src/ui/os_sdf_font.dt` (milli-units, `1000 = 1.0 px`):**
  1. `dist_milli = (t - 128) * px_range_milli / 128`
  2. `alpha = f1(dist_milli, 0, smooth_milli)` (`sdf_alpha`, e.g. `smooth_milli = 500` for ~0.5 px AA feather)
  3. Optional bold/outline stroke: `stroke_d = f2(dist_milli, half_width_milli)` (`sdf_stroke`)
  4. Blend R/G/B channels against framebuffer: `f3(bg_ch, fg_ch, alpha)` (`sdf_gamma_blend`)
  5. Rounded glass/tooltip backgrounds without `sqrt`: `f4(px, py, half_w, half_h)` (`sdf_box_dist`)

- **In `DitNative/src/sdf.dt` (`x16` fixed-point, register-only ARM64 fast path):**
  1. `dist_x16 = (t - 128) * px_range_x16 / 128`
  2. `alpha = f141(dist_x16)` (`sdf_cov`: smooth 0..255 ramp across ~1.4 px edge)
  3. Combine with procedural SDF shapes: `f142`/`f149` (circle), `f143`/`f145` (rounded rect), `f144`/`f146` (pill/capsule), `f147` (ring), `f148`/`f161` (anti-aliased vector segment).

For MSDF texels `(r, g, b)`, substitute `t = max(min(r, g), min(max(r, g), b))` before step 1.

---

## 3. Generating Minimal Device-Tree Source (`.dts`) Skeletons

Use [`tools/gen_board_dts.sh`](../tools/gen_board_dts.sh) to emit valid minimal DTS files for supported targets:

```bash
# Print to stdout
./tools/gen_board_dts.sh qemu-rv32-virt
./tools/gen_board_dts.sh visionfive2
./tools/gen_board_dts.sh rp2040

# Write to file
./tools/gen_board_dts.sh --out build/visionfive2.dts visionfive2

# Compile to DTB (requires device-tree-compiler)
dtc -I dts -O dtb -o build/visionfive2.dtb build/visionfive2.dts
```

---

## 4. Physical Board Flash & Boot Instructions

### 4.1 RP2040 (Dual ARM Cortex-M0+, no MMU)

> Requires a host ARM bare-metal image (`arm-none-eabi` / Thumb-1) with RP2040 2nd-stage XIP bootloader (`boot2`).

1. **Generate DTS reference:**
   ```bash
   ./tools/gen_board_dts.sh --out build/rp2040.dts rp2040
   ```
2. **Build & convert to UF2:**
   ```bash
   arm-none-eabi-objcopy -O binary build/ditos-rp2040.elf build/ditos-rp2040.bin
   # Convert ELF/BIN to UF2 with picotool or elf2uf2
   elf2uf2 build/ditos-rp2040.elf build/ditos-rp2040.uf2
   ```
3. **Enter BOOTSEL mode:** Hold the **BOOTSEL** button while plugging USB (the board mounts as mass-storage drive `RPI-RP2`).
4. **Flash:**
   ```bash
   cp build/ditos-rp2040.uf2 /media/$USER/RPI-RP2/
   # Or with picotool:
   picotool load -f build/ditos-rp2040.elf && picotool reboot
   ```
5. **Console:** Connect UART0 (`GP0` TX, `GP1` RX, `GND`) at **115200 8N1**:
   ```bash
   minicom -D /dev/ttyACM0 -b 115200
   ```

### 4.2 ESP32-C3 (Single-core RV32IMC, 400 KB SRAM, no MMU)

1. **Build RV32 flat binary** (matching `-march=rv32im` / `rv32imc`):
   ```bash
   ./tools/build_mvp_riscv.sh
   llvm-objcopy -O binary build/ditos-rv32.elf build/ditos-esp32c3.bin
   ```
   *(For standalone hardware boot without ESP-IDF, link with an ESP32-C3 linker script placing `.text.boot` in IRAM `0x40380000` / flash-mapped `0x42000000`, and route `uart_putc` to `UART0_FIFO_REG = 0x60000000`.)*
2. **Enter download mode:** Hold **BOOT** (`GPIO9`), tap **RESET** (`EN`), release **BOOT**.
3. **Flash via `esptool.py`:**
   ```bash
   esptool.py --chip esp32c3 --port /dev/ttyACM0 --baud 460800 \
     elf2image --flash_mode dio --flash_size 4MB \
     -o build/ditos-esp32c3-img.bin build/ditos-rv32.elf

   esptool.py --chip esp32c3 --port /dev/ttyACM0 --baud 460800 \
     write_flash 0x0 build/ditos-esp32c3-img.bin
   ```
4. **Boot & console:** Tap **RESET** and monitor USB-Serial/JTAG or UART0 at **115200 8N1**:
   ```bash
   python3 -m serial.tools.miniterm /dev/ttyACM0 115200
   ```

### 4.3 StarFive VisionFive 2 (JH7110, Quad-core RV64GC)

1. **Generate DTS and compile DTB:**
   ```bash
   ./tools/gen_board_dts.sh --out build/visionfive2.dts visionfive2
   dtc -I dts -O dtb -o build/visionfive2.dtb build/visionfive2.dts
   ```
2. **Prepare boot image:**
   Link your RV64 DitOS kernel image at `0x40200000` (OpenSBI payload offset on JH7110) and convert to flat binary:
   ```bash
   llvm-objcopy -O binary build/ditos-vf2.elf build/ditos-vf2.bin
   ```
3. **Copy to microSD FAT32 boot partition** (alongside vendor U-Boot SPL + OpenSBI `fw_payload.bin`):
   ```bash
   cp build/ditos-vf2.bin build/visionfive2.dtb /mnt/vf2-boot/
   ```
4. **Boot via U-Boot (UART0 at 115200 8N1, GPIO6 TX / GPIO8 RX):**
   ```text
   fatload mmc 1:1 0x40200000 ditos-vf2.bin
   fatload mmc 1:1 0x46000000 visionfive2.dtb
   go 0x40200000
   ```
   *(Set the onboard boot-mode DIP switches to SD card boot before powering on.)*

### 4.4 Raspberry Pi 4 / 5 (ARM64 Cortex-A72 / Cortex-A76)

1. **Build bare-metal AArch64 image:**
   ```bash
   ./tools/build_mvp_arm64.sh
   llvm-objcopy -O binary build/ditos-arm64.elf build/kernel8.img
   ```
   *(Pi 4 PL011 UART0 base is `0xFE201000`; Pi 5 RP1 UART0 base is `0x107D001000` via debug UART header — adjust UART base when targeting physical silicon instead of QEMU `virt` `0x09000000`.)*
2. **Prepare FAT32 microSD boot partition** containing official firmware (`start4.elf`, `fixup4.dat`, and `bcm2711-rpi-4-b.dtb` for Pi 4; or EEPROM firmware for Pi 5) plus `kernel8.img`.
3. **Configure `config.txt`:**
   ```ini
   arm_64bit=1
   kernel=kernel8.img
   enable_uart=1
   uart_2ndstage=1
   # Pi 4 load address matching standard AArch64 Image layout
   kernel_address=0x80000
   ```
4. **Boot & console:**
   - **Pi 4:** Insert SD card, attach USB-UART to `GPIO14` (TX) / `GPIO15` (RX) / `GND` at **115200 8N1**.
   - **Pi 5:** Attach 3-pin JST-SH UART Debug Probe to the dedicated UART header between the micro-HDMI ports at **115200 8N1**.
