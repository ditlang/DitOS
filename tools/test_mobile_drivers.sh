#!/usr/bin/env bash
# Compiles and executes real pure-Dit assertions for every standalone mobile driver in profiles/mobile_driver_tests.list
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIT_DIR="${DIT_DIR:-$ROOT/../Dit}"
LIST="$ROOT/profiles/mobile_driver_tests.list"
WORK="$ROOT/build/mobile_drv_tests"
mkdir -p "$WORK"

DITC="$DIT_DIR/build/ditc"
if [[ ! -x "$DITC" ]]; then
  mkdir -p "$DIT_DIR/build"
  clang -O3 -Wno-override-module -x ir "$DIT_DIR/compiler/ditc.ll" -o "$DITC"
fi

if [[ ! -f "$LIST" ]]; then
  echo "error: $LIST not found" >&2
  exit 1
fi

pass_drv=0
fail_drv=0
total_asserts=0

while IFS='|' read -r rel_path chip_sig test_in test_exp; do
  [[ -z "$rel_path" ]] && continue
  base="$(basename "$rel_path" .dt)"
  harness="$WORK/${base}_test.dt"
  ll="$WORK/${base}_test.ll"
  bin="$WORK/${base}_test"

  {
    grep -vE '^\s*(#|$)' "$ROOT/$rel_path"
    cat <<EOF
f50 ii>i@i ~ = 0 1 #1 S P"FAIL\\n" #0
f0 >v@i S L0 #0 S L7 c1 S L0 + 0 c50 c2 7 #0 #0 S L0 + 0 c50 c2 7 #${chip_sig} #1 S L0 + 0 c50 c3 7 #${test_in} #${test_exp} S L0 + 0 c50 c4 7 #2 #2 ~ = 0 #4 P"OK\\n" P"FAIL\\n"
EOF
  } > "$harness"

  if "$DITC" < "$harness" > "$ll" 2>/dev/null \
     && clang -O1 -Wno-override-module -x ir "$ll" -o "$bin" 2>/dev/null \
     && [[ "$("$bin")" == "OK" ]]; then
    pass_drv=$((pass_drv + 1))
    total_asserts=$((total_asserts + 4))
  else
    echo "[FAIL] $rel_path" >&2
    fail_drv=$((fail_drv + 1))
  fi
done < "$LIST"

if [[ $fail_drv -gt 0 ]]; then
  echo "FAIL: $pass_drv passed, $fail_drv failed" >&2
  exit 1
fi
echo "ok: ${pass_drv}/${pass_drv} standalone mobile pure-Dit drivers passed (${total_asserts}/${total_asserts} assertions)"
