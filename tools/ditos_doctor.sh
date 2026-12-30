#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIT_DIR="${DIT_DIR:-$ROOT/../Dit}"
FAIL=0

ok()   { printf "  [ok]   %s\n" "$1"; }
warn() { printf "  [warn] %s\n" "$1"; }
fail() { printf "  [FAIL] %s\n" "$1"; FAIL=1; }

echo "DitOS Doctor — Toolchain & Repository Health Check"
echo "=================================================="

echo "1. Toolchain:"
for tool in clang ld.lld python3; do
  if command -v "$tool" >/dev/null 2>&1; then
    ok "$tool ($(command -v "$tool"))"
  else
    fail "$tool missing"
  fi
done
if command -v qemu-system-riscv32 >/dev/null 2>&1; then
  ok "qemu-system-riscv32 ($(command -v qemu-system-riscv32))"
else
  warn "qemu-system-riscv32 not installed (needed for ./ditos mvp-run)"
fi
if [[ -x "$DIT_DIR/build/ditc" ]] || [[ -f "$DIT_DIR/compiler/ditc.ll" ]]; then
  ok "Dit compiler backend ($DIT_DIR/compiler/ditc.ll)"
else
  fail "Dit compiler not found at $DIT_DIR"
fi

echo "2. Core source tree:"
DT_COUNT=$(find "$ROOT/src" "$ROOT/kernel" "$ROOT/boot" -name '*.dt' | wc -l | tr -d ' ')
ok "$DT_COUNT pure-Dit (.dt) modules present"
for p in iot server mobile desktop all; do
  if [[ -f "$ROOT/profiles/${p}.conf" ]]; then
    ok "profile/${p}.conf"
  else
    fail "missing profiles/${p}.conf"
  fi
done

echo "3. Key artifacts:"
for f in tests/core_test.dt kernel/ditos_mvp.dt boot/riscv/mvp_start.S boot/arm64/mvp_start.S boot/x86_64/mvp_start.S; do
  if [[ -f "$ROOT/$f" ]]; then
    ok "$f"
  else
    fail "missing $f"
  fi
done

echo "=================================================="
if [[ "$FAIL" -ne 0 ]]; then
  echo "doctor: FAILED (fix items marked [FAIL] above)" >&2
  exit 1
fi
echo "doctor: HEALTHY"
