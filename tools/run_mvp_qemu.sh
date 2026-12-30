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

DISK="$ROOT/build/disk.img"
if [[ ! -f "$DISK" ]]; then
  dd if=/dev/zero of="$DISK" bs=512 count=64 2>/dev/null
fi

echo "Booting DitOS MVP bare-metal (zero Linux, zero OS, persistent VirtIO-blk: build/disk.img)..."
echo "Tip: type 'help', 'health', 'status', 'mem', 'tasks', 'ls', 'touch', 'sync', 'ui', 'infer write', 'agent read|write|sys|status', 'halt'"
exec qemu-system-riscv32 -machine virt -nographic -bios none \
  -global virtio-mmio.force-legacy=false \
  -kernel "$ELF" \
  -drive file="$DISK",format=raw,if=none,id=hd0 \
  -device virtio-blk-device,drive=hd0 \
  -netdev user,id=net0 \
  -device virtio-net-device,netdev=net0
