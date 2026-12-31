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

RAW_LL="$BUILD/ditos_mvp_i386_raw.ll"
NOSTD_LL="$BUILD/ditos_mvp_i386_nostd.ll"
KERNEL_OBJ="$BUILD/ditos_mvp_i386_kernel.o"
START_OBJ="$BUILD/i386_mvp_start.o"
ELF="$BUILD/ditos-mvp-i386.elf"

grep -vE '^\s*(#|$)' "$ROOT/kernel/ditos_mvp.dt" | "$DITC" > "$RAW_LL"
sed -e "s/4096/1024/g" "$DIT_DIR/compiler/dit_nostd.ll" > "$NOSTD_LL"
awk '
  /^define i32 @dit_f[0-9]+/ { keep=1 }
  keep { gsub(/, !tbaa ![0-9]+/, ""); print }
  keep && /^\}/ { keep=0; print "" }
' "$RAW_LL" >> "$NOSTD_LL"

clang --target=i686-none-elf -m32 -ffreestanding -nostdlib -O2 \
  -Wno-override-module -c -x ir "$NOSTD_LL" -o "$KERNEL_OBJ"
clang --target=i686-none-elf -m32 -ffreestanding -nostdlib -c \
  "$ROOT/boot/i386/mvp_start.S" -o "$START_OBJ"
ld.lld -m elf_i386 -T "$ROOT/boot/linker/i386.ld" -o "$ELF" "$START_OBJ" "$KERNEL_OBJ"

echo "Built bare-metal i386/i686 Multiboot1 DitOS image: $ELF"
ls -lh "$ELF"
