#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIT_DIR="${DIT_DIR:-$ROOT/../Dit}"
OUT_DIR="$ROOT/build"
mkdir -p "$OUT_DIR"

# 1. Compile pure-Dit bare-metal MVP kernel (zero OS, zero libc, zero Linux)
DITC="$DIT_DIR/build/ditc"
if [[ ! -x "$DITC" ]]; then
  mkdir -p "$DIT_DIR/build"
  clang -O3 -Wno-override-module -x ir "$DIT_DIR/compiler/ditc.ll" -o "$DITC"
fi
SLOTS="${SLOTS:-192}"
sed '/^[[:space:]]*#/d' "$ROOT/kernel/ditos_mvp.dt" | "$DITC" > "$OUT_DIR/mvp_raw.ll"
sed "s/4096/${SLOTS}/g" "$DIT_DIR/compiler/dit_nostd.ll" > "$OUT_DIR/mvp_nostd.ll"
awk '
  /^define i32 @dit_f[0-9]+/ { keep=1 }
  keep { gsub(/, !tbaa ![0-9]+/, ""); print }
  keep && /^\}/ { keep=0; print "" }
' "$OUT_DIR/mvp_raw.ll" >> "$OUT_DIR/mvp_nostd.ll"
clang --target=riscv32-unknown-elf -march=rv32im -mabi=ilp32 -ffreestanding -nostdlib -Oz \
  -ffunction-sections -fdata-sections -Wno-override-module -c -x ir "$OUT_DIR/mvp_nostd.ll" -o "$OUT_DIR/ditos_mvp.o"

# 2. Assemble minimal RISC-V NS16550 UART boot stub
clang --target=riscv32-unknown-elf -march=rv32im -mabi=ilp32 -ffreestanding -nostdlib -Oz \
  -ffunction-sections -fdata-sections -c "$ROOT/boot/riscv/mvp_start.S" -o "$OUT_DIR/mvp_start.o"

# 3. Link into standalone bare-metal ELF image (drop dead sections & symbols)
ld.lld -m elf32lriscv --gc-sections --strip-all -T "$ROOT/boot/linker/riscv.ld" \
  "$OUT_DIR/mvp_start.o" "$OUT_DIR/ditos_mvp.o" \
  -o "$OUT_DIR/ditos-mvp-rv32.elf"

echo "Built bare-metal zero-OS DitOS MVP image: $OUT_DIR/ditos-mvp-rv32.elf"
ls -lh "$OUT_DIR/ditos-mvp-rv32.elf"
