#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "=== DitOS v0.3.0-mvp Real Footprint Benchmark ==="
echo ""

# Ensure fresh builds for all profiles and ELFs
./tools/build_profile.sh iot rv32imc >/dev/null
./tools/build_profile.sh server x86_64 >/dev/null
./tools/build_profile.sh mobile aarch64 >/dev/null
./tools/build_profile.sh desktop x86_64 >/dev/null
./tools/build_mvp_riscv.sh >/dev/null
./tools/build_mvp_arm64.sh >/dev/null
./tools/build_mvp_x86_64.sh >/dev/null

echo "--- 1. Section Sizes (bytes via 'size') ---"
size \
  build/profiles/ditos_iot_rv32imc.o \
  build/profiles/ditos_server_x86_64.o \
  build/profiles/ditos_mobile_aarch64.o \
  build/profiles/ditos_desktop_x86_64.o \
  build/ditos-mvp-rv32.elf \
  build/ditos-mvp-arm64.elf \
  build/ditos-mvp-x86_64.elf

echo ""
echo "--- 2. Final Bootable ELF File Sizes (bytes) ---"
for f in build/ditos-mvp-rv32.elf build/ditos-mvp-arm64.elf build/ditos-mvp-x86_64.elf; do
  printf "  %-30s %s bytes\n" "$f" "$(wc -c < "$f" | tr -d ' ')"
done

echo ""
echo "--- 3. Live QEMU Boot + Command + Halt Wall-Clock Time (5 runs, RV32 bare-metal) ---"
if command -v qemu-system-riscv32 >/dev/null 2>&1; then
  python3 - <<'PY'
import subprocess, time

times = []
for i in range(5):
    t0 = time.perf_counter()
    p = subprocess.run(
        ["qemu-system-riscv32", "-machine", "virt", "-nographic", "-bios", "none",
         "-kernel", "build/ditos-mvp-rv32.elf"],
        input=b"health\nstatus\nmem\ntasks\nls\ntouch\nsync\nui\ninfer write\nagent read\nhalt\n",
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=10,
    )
    dt_ms = (time.perf_counter() - t0) * 1000.0
    if p.returncode != 0 or b"DitOS halted." not in p.stdout:
        raise SystemExit(f"run {i+1} failed (rc={p.returncode})")
    times.append(dt_ms)
    print(f"  run {i+1}: {dt_ms:.1f} ms")

avg = sum(times) / len(times)
print(f"  avg:   {avg:.1f} ms (min {min(times):.1f} ms, max {max(times):.1f} ms) — includes QEMU process startup")
PY
else
  echo "  skipped (qemu-system-riscv32 not installed)"
fi

echo ""
echo "--- 4. Pure-Dit Host Assertion Execution Time (95/95 tests) ---"
python3 - <<'PY'
import subprocess, time
subprocess.run(["./tools/test_linux.sh"], stdout=subprocess.DEVNULL, check=True)
t0 = time.perf_counter()
p = subprocess.run(["./build/flat_test"], stdout=subprocess.PIPE, check=True)
dt_ms = (time.perf_counter() - t0) * 1000.0
print(f"  build/flat_test (95 assertions): {dt_ms:.2f} ms -> {p.stdout.decode().strip()}")
PY
