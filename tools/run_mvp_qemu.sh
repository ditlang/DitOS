#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ELF="$ROOT/build/ditos-mvp-rv32.elf"

if [[ ! -f "$ELF" ]]; then
  "$ROOT/tools/build_mvp_riscv.sh"
fi

if ! command -v qemu-system-riscv32 >/dev/null 2>&1; then
  echo "error: qemu-system-riscv32 not installed (sudo apt-get install qemu-system-misc)" >&2
  exit 1
fi

echo "Booting DitOS MVP bare-metal (zero Linux, zero OS)..."
echo "Tip: type 'help', 'status', 'mem', 'tasks', 'ls', 'touch', 'agent read|write|sys|status', 'halt'"
exec qemu-system-riscv32 -machine virt -nographic -bios none -kernel "$ELF"
