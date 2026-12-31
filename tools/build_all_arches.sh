#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIT_DIR="${DIT_DIR:-$ROOT/../Dit}"
OUT_DIR="$ROOT/build/arches"
mkdir -p "$OUT_DIR"

DITC="$DIT_DIR/build/ditc"
if [[ ! -x "$DITC" ]]; then
  mkdir -p "$DIT_DIR/build"
  clang -O3 -Wno-override-module -x ir "$DIT_DIR/compiler/ditc.ll" -o "$DITC"
fi

# Emit architecture-independent LLVM IR from pure-Dit kernel once
RAW_LL="$OUT_DIR/ditos_mvp_raw.ll"
NOSTD_LL="$OUT_DIR/ditos_mvp_nostd.ll"
SLOTS="${SLOTS:-192}"
sed '/^[[:space:]]*#/d' "$ROOT/kernel/ditos_mvp.dt" | "$DITC" > "$RAW_LL"
sed "s/4096/${SLOTS}/g" "$DIT_DIR/compiler/dit_nostd.ll" > "$NOSTD_LL"
awk '
  /^define i32 @dit_f[0-9]+/ { keep=1 }
  keep { gsub(/, !tbaa ![0-9]+/, ""); print }
  keep && /^\}/ { keep=0; print "" }
' "$RAW_LL" >> "$NOSTD_LL"

TARGETS=(
  "rv32im:riscv32-unknown-elf:-march=rv32im -mabi=ilp32"
  "rv32imc:riscv32-unknown-elf:-march=rv32imc -mabi=ilp32"
  "rv64gc:riscv64-unknown-elf:-march=rv64gc -mabi=lp64d"
  "aarch64:aarch64-none-elf:"
  "thumbv7em:thumbv7em-none-eabihf:"
  "thumbv6m:thumbv6m-none-eabi:"
  "x86_64:x86_64-none-elf:"
  "i686:i686-none-elf:"
)

echo "Building pure-Dit freestanding no_std kernel across ${#TARGETS[@]} targets (sram=$((SLOTS * 4))B, -Oz)..."
for entry in "${TARGETS[@]}"; do
  IFS=':' read -r name triple extra <<< "$entry"
  out="$OUT_DIR/ditos_mvp_${name}.o"
  # shellcheck disable=SC2086
  clang --target="$triple" $extra -ffreestanding -nostdlib -Oz \
    -ffunction-sections -fdata-sections -Wno-override-module -c -x ir "$NOSTD_LL" -o "$out"
  size=$(wc -c < "$out" | tr -d ' ')
  printf "  [ok] %-10s (%-22s) -> %s (%s bytes)\n" "$name" "$triple" "$out" "$size"
done

# Also link standalone bootable ELFs where arch boot stubs exist
"$ROOT/tools/build_mvp_riscv.sh" >/dev/null
"$ROOT/tools/build_mvp_riscv64.sh" >/dev/null
"$ROOT/tools/build_mvp_arm64.sh" >/dev/null
"$ROOT/tools/build_mvp_x86_64.sh" >/dev/null
"$ROOT/tools/build_mvp_i386.sh" >/dev/null
echo "Linked bootable bare-metal ELFs: build/ditos-mvp-{rv32,rv64,arm64,x86_64,i386}.elf"
