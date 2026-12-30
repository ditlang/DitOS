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

RAW_LL="$BUILD/ditos_unified_mmu_raw.ll"
NOSTD_LL="$BUILD/ditos_unified_mmu_nostd.ll"
KERNEL_OBJ="$BUILD/ditos_unified_mmu.o"
START_OBJ="$BUILD/unified_start.o"
ELF="$BUILD/ditos-unified-rv32.elf"

grep -vE '^\s*(#|$)' "$ROOT/src/kernel/os_mmu_hw.dt" | "$DITC" > "$RAW_LL"
sed -e "s/4096/128/g" "$DIT_DIR/compiler/dit_nostd.ll" > "$NOSTD_LL"
awk '
  /^define i32 @dit_f[0-9]+/ { keep=1 }
  keep { gsub(/, !tbaa ![0-9]+/, ""); print }
  keep && /^\}/ { keep=0; print "" }
' "$RAW_LL" >> "$NOSTD_LL"

clang --target=riscv32-unknown-elf -march=rv32im -mabi=ilp32 -ffreestanding -nostdlib -O2 \
  -Wno-override-module -c -x ir "$NOSTD_LL" -o "$KERNEL_OBJ"
clang --target=riscv32-unknown-elf -march=rv32im -mabi=ilp32 -ffreestanding -nostdlib -c \
  "$ROOT/boot/riscv/unified_start.S" -o "$START_OBJ"
ld.lld -T "$ROOT/boot/linker/riscv.ld" -o "$ELF" "$START_OBJ" "$KERNEL_OBJ"

echo "Built unified bare-metal RV32 kernel: $ELF"
ls -lh "$ELF"
