#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIT_DIR="${DIT_DIR:-$ROOT/../Dit}"
OUT_DIR="$ROOT/build"
mkdir -p "$OUT_DIR"

DITC="$DIT_DIR/build/ditc"
if [[ ! -x "$DITC" ]]; then
  mkdir -p "$DIT_DIR/build"
  clang -O3 -Wno-override-module -x ir "$DIT_DIR/compiler/ditc.ll" -o "$DITC"
fi

SLOTS="${SLOTS:-192}"
sed '/^[[:space:]]*#/d' "$ROOT/kernel/ditos_mvp.dt" | "$DITC" > "$OUT_DIR/mvp_x86_64_raw.ll"
sed "s/4096/${SLOTS}/g" "$DIT_DIR/compiler/dit_nostd.ll" > "$OUT_DIR/mvp_x86_64_nostd.ll"
awk '
  /^define i32 @dit_f[0-9]+/ { keep=1 }
  keep { gsub(/, !tbaa ![0-9]+/, ""); print }
  keep && /^\}/ { keep=0; print "" }
' "$OUT_DIR/mvp_x86_64_raw.ll" >> "$OUT_DIR/mvp_x86_64_nostd.ll"

clang --target=x86_64-none-elf -ffreestanding -nostdlib -Oz \
  -ffunction-sections -fdata-sections -Wno-override-module -c -x ir "$OUT_DIR/mvp_x86_64_nostd.ll" -o "$OUT_DIR/ditos_mvp_x86_64.o"

clang --target=x86_64-none-elf -ffreestanding -nostdlib -Oz \
  -ffunction-sections -fdata-sections -c "$ROOT/boot/x86_64/mvp_start.S" -o "$OUT_DIR/mvp_x86_64_start.o"

ld.lld -m elf_x86_64 --gc-sections --strip-all -T "$ROOT/boot/linker/x86_64.ld" \
  "$OUT_DIR/mvp_x86_64_start.o" "$OUT_DIR/ditos_mvp_x86_64.o" \
  -o "$OUT_DIR/ditos-mvp-x86_64.elf"

echo "Built bare-metal zero-OS x86_64 DitOS MVP image: $OUT_DIR/ditos-mvp-x86_64.elf"
ls -lh "$OUT_DIR/ditos-mvp-x86_64.elf"
