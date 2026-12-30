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

RAW_LL="$BUILD/ditos_ditp_pkg_raw.ll"
NOSTD_LL="$BUILD/ditos_ditp_pkg_nostd.ll"
PKG_OBJ="$BUILD/ditos_ditp_pkg.o"
START_OBJ="$BUILD/ditp_loader_start.o"
ELF="$BUILD/ditos-ditp-loader-rv32.elf"

grep -vE '^\s*(#|$)' "$ROOT/src/pkg/os_app_pkg.dt" | "$DITC" > "$RAW_LL"
sed -e "s/4096/128/g" "$DIT_DIR/compiler/dit_nostd.ll" > "$NOSTD_LL"
awk '
  /^define i32 @dit_f[0-9]+/ { keep=1 }
  keep { gsub(/, !tbaa ![0-9]+/, ""); print }
  keep && /^\}/ { keep=0; print "" }
' "$RAW_LL" >> "$NOSTD_LL"

clang --target=riscv32-unknown-elf -march=rv32im -mabi=ilp32 -ffreestanding -nostdlib -O2 \
  -Wno-override-module -c -x ir "$NOSTD_LL" -o "$PKG_OBJ"
clang --target=riscv32-unknown-elf -march=rv32im -mabi=ilp32 -ffreestanding -nostdlib -c \
  "$ROOT/boot/riscv/ditp_loader_start.S" -o "$START_OBJ"
ld.lld -T "$ROOT/boot/linker/riscv.ld" -o "$ELF" "$START_OBJ" "$PKG_OBJ"

# Patch real IEEE CRC32 and SHA256-trunc[0..7] into the embedded 64-byte DITP v1 header
python3 - "$ELF" <<'PY'
import hashlib, struct, sys, zlib

elf_path = sys.argv[1]
with open(elf_path, "r+b") as f:
    data = bytearray(f.read())
    idx = data.find(b"DITP\x01\x00\x00\x00\x03\x00\x00\x00")
    if idx < 0:
        raise SystemExit("error: embedded DITP v1 header not found in ELF")
    payload_len = struct.unpack_from("<I", data, idx + 12)[0]
    payload = bytes(data[idx + 64 : idx + 64 + payload_len])
    crc32 = zlib.crc32(payload) & 0xFFFFFFFF
    sha8 = hashlib.sha256(payload).digest()[:8]
    struct.pack_into("<I", data, idx + 16, crc32)
    data[idx + 20 : idx + 28] = sha8
    f.seek(0)
    f.write(data)
    print(f"[ok] Patched DITP header @ offset 0x{idx:x}: payload={payload_len}B, crc32=0x{crc32:08x}, sha256_trunc={sha8.hex()}")
PY

echo "Built bare-metal DITP package loader & U-mode runner: $ELF"
ls -lh "$ELF"
