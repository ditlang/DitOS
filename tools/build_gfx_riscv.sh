#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIT_DIR="${DIT_DIR:-$ROOT/../Dit}"
BUILD="$ROOT/build"
mkdir -p "$BUILD"

DITC="$DIT_DIR/build/ditc"
if [[ ! -x "$DITC" ]]; then
  mkdir -p "$DIT_DIR/build"
  clang -O3 -Wno-override-module -x ir "$DIT_DIR/compiler/ditc.ll" -o "$DITC"
fi

RAW_LL="$BUILD/ditos_gfx_raw.ll"
NOSTD_LL="$BUILD/ditos_gfx_nostd.ll"
KERNEL_OBJ="$BUILD/ditos_gfx_kernel.o"
START_OBJ="$BUILD/gpu_start.o"
ELF="$BUILD/ditos-gfx-rv32.elf"

cat "$ROOT/kernel/ditos_gfx.dt" \
    "$ROOT/src/ui/os_wm_v2.dt" \
    "$ROOT/src/ui/os_clipboard.dt" \
    "$ROOT/src/ui/os_spotlight.dt" \
    "$ROOT/src/fs/os_vfs_finder.dt" \
    "$ROOT/src/fs/os_fat32_mini.dt" \
    "$ROOT/src/ui/os_utf8_bidi.dt" \
    "$ROOT/src/net/os_browser_audio.dt" \
    "$ROOT/src/ui/os_hidpi.dt" \
  | grep -vE '^\s*(#|$)' | "$DITC" > "$RAW_LL"
sed -e "s/4096/65536/g" "$DIT_DIR/compiler/dit_nostd.ll" > "$NOSTD_LL"
awk '
  /^define i32 @dit_f[0-9]+/ { keep=1 }
  keep { gsub(/, !tbaa ![0-9]+/, ""); print }
  keep && /^\}/ { keep=0; print "" }
' "$RAW_LL" >> "$NOSTD_LL"

clang --target=riscv32-unknown-elf -march=rv32im -mabi=ilp32 -ffreestanding -nostdlib -O2 \
  -Wno-override-module -c -x ir "$NOSTD_LL" -o "$KERNEL_OBJ"
clang --target=riscv32-unknown-elf -march=rv32im -mabi=ilp32 -ffreestanding -nostdlib -c \
  "$ROOT/boot/riscv/gpu_start.S" -o "$START_OBJ"
clang --target=riscv32-unknown-elf -march=rv32im -mabi=ilp32 -ffreestanding -nostdlib -c \
  "$ROOT/boot/riscv/font_aa.S" -o "$BUILD/font_aa.o"
clang --target=riscv32-unknown-elf -march=rv32im -mabi=ilp32 -ffreestanding -nostdlib -c \
  "$ROOT/boot/riscv/icons_aa.S" -o "$BUILD/icons_aa.o"
ld.lld -T "$ROOT/boot/linker/riscv.ld" -o "$ELF" "$START_OBJ" "$BUILD/font_aa.o" "$BUILD/icons_aa.o" "$KERNEL_OBJ"

echo "Built bare-metal VirtIO-GPU DitOS image: $ELF"
ls -lh "$ELF"
