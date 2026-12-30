#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
rm -rf "$DIST"
mkdir -p "$DIST"

echo "Packaging DitOS release artifacts into dist/..."

# 1. Build all modular profiles + full built-in
"$ROOT/tools/build_profile.sh" iot rv32imc
"$ROOT/tools/build_profile.sh" server x86_64
"$ROOT/tools/build_profile.sh" mobile aarch64
"$ROOT/tools/build_profile.sh" desktop x86_64
"$ROOT/tools/build_profile.sh" all rv32imc
"$ROOT/tools/build_profile.sh" all aarch64
"$ROOT/tools/build_profile.sh" all x86_64

cp "$ROOT"/build/profiles/ditos_*.o "$DIST/"

# 2. Build standalone bare-metal ELFs
"$ROOT/tools/build_mvp_riscv.sh"
"$ROOT/tools/build_mvp_arm64.sh"
"$ROOT/tools/build_mvp_x86_64.sh"
cp "$ROOT"/build/ditos-mvp-*.elf "$DIST/"

# 3. Pre-formatted persistent disk image
"$ROOT/tools/ditos_mkdisk.sh" "$DIST/ditos-disk.img" 64

# 4. Generate SHA-256 manifest & metadata
(
  cd "$DIST"
  sha256sum ditos_* ditos-mvp-*.elf ditos-disk.img > SHA256SUMS
)

cat > "$DIST/RELEASE.txt" <<EOF
DitOS v0.4.0-rc1
Built : $(date -u +"%Y-%m-%dT%H:%M:%SZ")
Commit: $(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo "unknown")
Targets: rv32imc, aarch64, x86_64 (plus 5 more LLVM targets via ./ditos build-all-arches)
EOF

echo "[ok] release packaged in $DIST:"
ls -lh "$DIST"
