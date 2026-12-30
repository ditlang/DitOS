#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIT_DIR="${DIT_DIR:-$ROOT/../Dit}"
ARCH="${1:-arm64}"
OUT_DIR="$ROOT/build"
mkdir -p "$OUT_DIR"

case "$ARCH" in
  arm64)
    ELF="$OUT_DIR/ditos-uart-arm64.elf"
    clang --target=aarch64-none-elf -ffreestanding -nostdlib -Os \
      -c "$ROOT/boot/arm64/uart_demo.S" -o "$OUT_DIR/uart_arm64_stub.o"
    sh "$DIT_DIR/tools/dit-embedded.sh" host "$ROOT/boot/uart_demo.dt" "$OUT_DIR/uart_demo_host.o"
    echo "note: cross-linking ELF requires aarch64 ld.lld/binutils; host UART object built cleanly."
    if command -v qemu-system-aarch64 >/dev/null 2>&1 && command -v ld.lld >/dev/null 2>&1; then
      # If full cross-toolchain is available, emit & run ELF directly
      echo "tip: link with -T boot/linker/arm64.ld and boot via:"
      echo "  qemu-system-aarch64 -machine virt -cpu cortex-a53 -nographic -kernel $ELF"
    fi
    ;;
  riscv)
    sh "$DIT_DIR/tools/dit-embedded.sh" rv32imc "$ROOT/boot/uart_demo.dt" "$OUT_DIR/uart_demo_rv32.o"
    echo "built RISC-V no_std object: $OUT_DIR/uart_demo_rv32.o"
    echo "tip: link boot/riscv/uart_demo.S + $OUT_DIR/uart_demo_rv32.o with -T boot/linker/riscv.ld"
    echo "  qemu-system-riscv32 -machine virt -nographic -bios none -kernel build/ditos-uart-rv32.elf"
    ;;
  *)
    echo "usage: $0 [arm64|riscv]" >&2
    exit 2
    ;;
esac
