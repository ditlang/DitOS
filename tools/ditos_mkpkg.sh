#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
Usage:
  ditos_mkpkg.sh pack <name> <input_file> <out.ditp> [--perms 0x03] [--version 1]
  ditos_mkpkg.sh verify <pkg.ditp> [--min-version 1] [--allowed-perms 0xffffffff]
EOF
  exit 2
}

if [[ $# -lt 2 ]]; then
  usage
fi

CMD="$1"
shift

python3 - "$CMD" "$@" <<'PY'
import hashlib
import os
import struct
import sys
import zlib

MAGIC = b"DITP"
HEADER_FMT = "<4sHHIII8sI32s"
HEADER_SIZE = struct.calcsize(HEADER_FMT)
assert HEADER_SIZE == 64

def parse_int(val: str) -> int:
    return int(val, 0)

def die(msg: str, code: int = 1) -> None:
    print(f"error: {msg}", file=sys.stderr)
    sys.exit(code)

def usage_err(msg: str) -> None:
    print(f"error: {msg}", file=sys.stderr)
    sys.exit(2)

def cmd_pack(args: list[str]) -> None:
    if len(args) < 3:
        usage_err("pack requires <name> <input_file> <out.ditp>")
    name, in_path, out_path = args[0], args[1], args[2]
    perms = 0x03
    version = 1

    i = 3
    while i < len(args):
        flag = args[i]
        if flag == "--perms" and i + 1 < len(args):
            perms = parse_int(args[i + 1])
            i += 2
        elif flag == "--version" and i + 1 < len(args):
            version = parse_int(args[i + 1])
            i += 2
        else:
            usage_err(f"unknown or incomplete flag: {flag}")

    if not (0 <= version <= 0xFFFF):
        usage_err(f"version out of u16 range: {version}")
    if not (0 <= perms <= 0xFFFFFFFF):
        usage_err(f"perms out of u32 range: {perms}")

    name_bytes = name.encode("utf-8")
    if len(name_bytes) > 31:
        usage_err(f"package name exceeds 31 UTF-8 bytes: {name}")
    name_padded = name_bytes.ljust(32, b"\x00")

    if not os.path.isfile(in_path):
        die(f"input file not found: {in_path}")

    with open(in_path, "rb") as f:
        payload = f.read()

    payload_len = len(payload)
    if payload_len > 0xFFFFFFFF:
        die("payload exceeds u32 max size")

    crc32 = zlib.crc32(payload) & 0xFFFFFFFF
    sha256_trunc = hashlib.sha256(payload).digest()[:8]

    header = struct.pack(
        HEADER_FMT,
        MAGIC,
        version,
        0,  # flags (reserved)
        perms,
        payload_len,
        crc32,
        sha256_trunc,
        0,  # reserved
        name_padded,
    )

    out_dir = os.path.dirname(os.path.abspath(out_path))
    os.makedirs(out_dir, exist_ok=True)
    with open(out_path, "wb") as f:
        f.write(header)
        f.write(payload)

    print(
        f"[ok] packed DITP package: {out_path} "
        f"(name={name}, version={version}, perms=0x{perms:08x}, "
        f"payload={payload_len}B, crc32=0x{crc32:08x}, "
        f"sha256_trunc={sha256_trunc.hex()})"
    )

def cmd_verify(args: list[str]) -> None:
    if len(args) < 1:
        usage_err("verify requires <pkg.ditp>")
    pkg_path = args[0]
    min_version = 1
    allowed_perms = 0xFFFFFFFF

    i = 1
    while i < len(args):
        flag = args[i]
        if flag == "--min-version" and i + 1 < len(args):
            min_version = parse_int(args[i + 1])
            i += 2
        elif flag == "--allowed-perms" and i + 1 < len(args):
            allowed_perms = parse_int(args[i + 1])
            i += 2
        else:
            usage_err(f"unknown or incomplete flag: {flag}")

    if not os.path.isfile(pkg_path):
        die(f"package file not found: {pkg_path}")

    with open(pkg_path, "rb") as f:
        data = f.read()

    if len(data) < HEADER_SIZE:
        die(f"truncated DITP header: got {len(data)}B, expected >= {HEADER_SIZE}B")

    magic, version, flags, perms, payload_len, crc32, sha256_trunc, reserved, name_raw = (
        struct.unpack_from(HEADER_FMT, data, 0)
    )

    if magic != MAGIC:
        die(f"invalid magic: got {magic!r}, expected {MAGIC!r}")
    if version < min_version:
        die(f"version {version} below minimum {min_version}")
    if perms & ~allowed_perms:
        die(f"perm_mask 0x{perms:08x} exceeds allowed mask 0x{allowed_perms:08x}")

    payload = data[HEADER_SIZE:]
    if len(payload) != payload_len:
        die(f"payload length mismatch: header={payload_len}B, actual={len(payload)}B")

    actual_crc = zlib.crc32(payload) & 0xFFFFFFFF
    if actual_crc != crc32:
        die(f"CRC32 mismatch: header=0x{crc32:08x}, actual=0x{actual_crc:08x}")

    actual_sha = hashlib.sha256(payload).digest()[:8]
    if actual_sha != sha256_trunc:
        die(
            f"SHA256-trunc mismatch: header={sha256_trunc.hex()}, actual={actual_sha.hex()}"
        )

    name = name_raw.split(b"\x00", 1)[0].decode("utf-8", errors="replace")
    print(
        f"[ok] verified DITP package: {pkg_path} "
        f"(name={name}, version={version}, perms=0x{perms:08x}, "
        f"payload={payload_len}B, crc32=0x{crc32:08x}, "
        f"sha256_trunc={sha256_trunc.hex()}, flags={flags}, reserved={reserved})"
    )

cmd = sys.argv[1]
rest = sys.argv[2:]
if cmd == "pack":
    cmd_pack(rest)
elif cmd == "verify":
    cmd_verify(rest)
else:
    usage_err(f"unknown command: {cmd}")
PY
