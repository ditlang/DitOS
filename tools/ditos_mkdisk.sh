#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/build/disk.img}"
SIZE_KB="${2:-64}"

if [[ "$SIZE_KB" -lt 4 ]]; then
  echo "error: disk size must be >= 4 KB" >&2
  exit 2
fi

mkdir -p "$(dirname "$OUT")"
python3 - "$OUT" "$SIZE_KB" <<'PY'
import struct, sys

out_path, size_kb = sys.argv[1], int(sys.argv[2])
total_bytes = size_kb * 1024
buf = bytearray(total_bytes)

# Pre-format sector 0 with valid DitOS "DITB" superblock matching os_blk.dt & kernel/ditos_mvp.dt
MAGIC = 0x44495442  # "DITB"
file_count = 2
used_bytes = 128
seq = 1
checksum = file_count * 31 + used_bytes * 7 + seq * 13 + 17
struct.pack_into("<IIIII", buf, 0, MAGIC, file_count, used_bytes, seq, checksum)

with open(out_path, "wb") as f:
    f.write(buf)

print(f"[ok] formatted DitOS disk image: {out_path} ({size_kb} KB, magic=DITB, files={file_count}, used={used_bytes}B, seq={seq}, checksum={checksum})")
PY
