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

RAW_LL="$BUILD/ditos_mvp_rv64_raw.ll"
NOSTD_LL="$BUILD/ditos_mvp_rv64_nostd.ll"
KERNEL_OBJ="$BUILD/ditos_mvp_rv64_kernel.o"
START_OBJ="$BUILD/rv64_mvp_start.o"
ELF="$BUILD/ditos-mvp-rv64.elf"

grep -vE '^\s*(#|$)' "$ROOT/kernel/ditos_mvp.dt" | "$DITC" > "$RAW_LL"
sed -e "s/4096/1024/g" "$DIT_DIR/compiler/dit_nostd.ll" > "$NOSTD_LL"
awk '
  /^define i32 @dit_f[0-9]+/ { keep=1 }
  keep { gsub(/, !tbaa ![0-9]+/, ""); print }
  keep && /^\}/ { keep=0; print "" }
' "$RAW_LL" >> "$NOSTD_LL"

clang --target=riscv64-unknown-elf -march=rv64gc -mabi=lp64d -mcmodel=medany -ffreestanding -nostdlib -O2 \
  -Wno-override-module -c -x ir "$NOSTD_LL" -o "$KERNEL_OBJ"
clang --target=riscv64-unknown-elf -march=rv64gc -mabi=lp64d -mcmodel=medany -ffreestanding -nostdlib -c \
  "$ROOT/boot/riscv64/mvp_start.S" -o "$START_OBJ"
ld.lld -T "$ROOT/boot/linker/riscv64.ld" -o "$ELF" "$START_OBJ" "$KERNEL_OBJ"

echo "Built bare-metal RV64GC DitOS image: $ELF"
ls -lh "$ELF"
