#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIT_DIR="${DIT_DIR:-$ROOT/../Dit}"
ENTRY="${1:-$ROOT/tests/core_test.dt}"
OUT_DIR="$ROOT/build"
mkdir -p "$OUT_DIR"

DITC="$DIT_DIR/build/ditc"
if [[ ! -x "$DITC" ]]; then
  if [[ -f "$DIT_DIR/compiler/ditc.ll" ]]; then
    mkdir -p "$DIT_DIR/build"
    clang -O3 -Wno-override-module -x ir "$DIT_DIR/compiler/ditc.ll" -o "$DITC"
  else
    echo "error: ditc.ll not found at $DIT_DIR/compiler/ditc.ll" >&2
    exit 1
  fi
fi

# Flatten recursive `u <path.dt>` imports into a single pure-Dit stream
FLAT="$OUT_DIR/flat_test.dt"
python3 - "$ROOT" "$ENTRY" "$FLAT" <<'PY'
import os, sys

root, entry, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
seen = set()
lines = []

def load(path):
    apath = os.path.abspath(path)
    if apath in seen:
        return
    seen.add(apath)
    with open(apath, "r", encoding="utf-8") as f:
        for raw in f:
            s = raw.strip()
            if not s or s.startswith("#") or s.startswith(";;"):
                continue
            if s.startswith("u "):
                rel = s[2:].strip().split()[0]
                cand = os.path.join(root, rel)
                if not os.path.exists(cand):
                    cand = os.path.join(os.path.dirname(apath), rel)
                load(cand)
            else:
                lines.append(s)

load(entry)
with open(out_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")
PY

LL="$OUT_DIR/flat_test.ll"
BIN="$OUT_DIR/flat_test"

"$DITC" < "$FLAT" > "$LL"
clang -O2 -Wno-override-module -x ir "$LL" -o "$BIN"
"$BIN"
