#!/usr/bin/env bash
# Compiles and executes real deterministic assertions across all 8 Phase 1-4 pure-Dit modules
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIT_DIR="${DIT_DIR:-$ROOT/../Dit}"
WORK="$ROOT/build/phase_tests"
mkdir -p "$WORK"

DITC="$DIT_DIR/build/ditc"
if [[ ! -x "$DITC" ]]; then
  mkdir -p "$DIT_DIR/build"
  clang -O3 -Wno-override-module -x ir "$DIT_DIR/compiler/ditc.ll" -o "$DITC"
fi

pass_mod=0
fail_mod=0
total_asserts=0

run_case() {
  local name="$1" rel_path="$2" body="$3" expected_n="$4"
  local harness="$WORK/${name}_test.dt"
  local ll="$WORK/${name}_test.ll"
  local bin="$WORK/${name}_test"

  {
    grep -vE '^\s*(#|$)' "$ROOT/$rel_path"
    printf 'f50 ii>i@i ~ = 0 1 #1 S P"FAIL\\n" #0\n'
    printf 'f0 >v@i S L0 #0 %s ~ = 0 #%s P"OK\\n" P"FAIL\\n"\n' "$body" "$expected_n"
  } > "$harness"

  if "$DITC" < "$harness" > "$ll" 2>/dev/null \
     && clang -O1 -Wno-override-module -x ir "$ll" -o "$bin" 2>/dev/null \
     && [[ "$("$bin")" == "OK" ]]; then
    echo "  [ok] $name ($expected_n/$expected_n assertions)"
    pass_mod=$((pass_mod + 1))
    total_asserts=$((total_asserts + expected_n))
  else
    echo "  [FAIL] $name ($rel_path)" >&2
    fail_mod=$((fail_mod + 1))
  fi
}

echo "Running Phase 1-4 pure-Dit verification suite..."
run_case "os_mmu_hw"     "src/kernel/os_mmu_hw.dt"     'S L0 + 0 c50 c1 #4 #19 #4115 S L0 + 0 c50 c2 #4115 #1 S L0 + 0 c50 c2 #4096 #0 S L0 + 0 c50 c3 #19 #3 #1 S L0 + 0 c50 c4 #8192 #4096 #2 S L0 + 0 c50 c5 #10 #0 #1 S L0 + 0 c50 c5 #120 #0 #0' 7
run_case "os_fs_journal" "src/fs/os_fs_journal.dt"     'S L7 c1 #8 #64 S L0 + 0 c50 c2 7 #1 S L0 + 0 c50 c5 7 #1 S L0 + 0 c50 c3 7 #4 #1 S L0 + 0 c50 c4 7 #1 S L0 + 0 c50 c5 7 #0' 5
run_case "os_net_stack"  "src/net/os_net_stack.dt"     'S L0 + 0 c50 c1 #65536 #65534 S L0 + 0 c50 c2 #69 #40 #20 #1 S L0 + 0 c50 c3 #16 #64 #1 S L0 + 0 c50 c4 #100 #20 #1 #121 S L0 + 0 c50 c5 #42 #42 #1 #1' 5
run_case "os_crypto_vec" "src/security/os_crypto_vec.dt" 'S L0 + 0 c50 c1 #77 #77 #1 S L0 + 0 c50 c1 #77 #78 #0 S L0 + 0 c50 c3 #99 #99 #1 #1 S L0 + 0 c50 c4 #10 #11 S L0 + 0 c50 c5 #0 #1 #1 S L0 + 0 c50 c5 #1 #2 #2' 6
run_case "os_wm"         "src/ui/os_wm.dt"             'S L7 c1 #640 #480 S L0 + 0 c50 c2 7 #3 #3 S L0 + 0 c50 c3 #700 #100 #640 #540 S L0 + 0 c50 c4 7 #120 #80 #1 S L0 + 0 c50 c5 7 #1 S L0 + 0 c50 c5 7 #0' 5
run_case "os_sdf_font"   "src/ui/os_sdf_font.dt"       'S L0 + 0 c50 c2 #50 #10 #40 S L0 + 0 c50 c3 #0 #255 #128 #128 S L0 + 0 c50 c4 #20 #10 #10 #10 #10' 3
run_case "os_ai_quant"   "src/agent/os_ai_quant.dt"    'S L0 + 0 c50 c1 #200 #127 S L0 + 0 c50 c2 #3 #4 #5 #6 #42 S L0 + 0 c50 c3 #-5 #0 S L0 + 0 c50 c4 #50 #200 #10 S L0 + 0 c50 c5 #200 #500 #0 #1 S L0 + 0 c50 c5 #200 #500 #1 #0' 6
run_case "os_app_pkg"    "src/pkg/os_app_pkg.dt"       'S L0 + 0 c50 c1 #1145656400 #1 S L0 + 0 c50 c1 #1145656144 #0 S L0 + 0 c50 c2 #3 #7 #1 S L0 + 0 c50 c3 #64 #128 #256 #1 S L0 + 0 c50 c4 #1145656400 #2 #1 #1 #1' 5

if [[ $fail_mod -gt 0 ]]; then
  echo "FAIL: $pass_mod passed, $fail_mod failed" >&2
  exit 1
fi
echo "ok: ${pass_mod}/${pass_mod} Phase 1-4 pure-Dit modules passed (${total_asserts}/${total_asserts} assertions)"
