#!/usr/bin/env bash
# Compiles pure-Dit GUI v7 modules (os_wm_v2, os_clipboard, os_spotlight) together
# with ../Dit/build/ditc and runs a C test harness with 45+ concrete assertions.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIT_DIR="${DIT_DIR:-$ROOT/../Dit}"
WORK="$ROOT/build/gui_v7_tests"
mkdir -p "$WORK"

DITC="$DIT_DIR/build/ditc"
if [[ ! -x "$DITC" ]]; then
  mkdir -p "$DIT_DIR/build"
  clang -O3 -Wno-override-module -x ir "$DIT_DIR/compiler/ditc.ll" -o "$DITC"
fi

SRC="$WORK/gui_v7.dt"
LL="$WORK/gui_v7.ll"
OBJ="$WORK/gui_v7.o"
HARNESS="$WORK/harness.c"
BIN="$WORK/test_gui_v7"

cat "$ROOT/src/ui/os_wm_v2.dt" \
    "$ROOT/src/ui/os_clipboard.dt" \
    "$ROOT/src/ui/os_spotlight.dt" \
  | grep -vE '^\s*(#|$)' > "$SRC"

"$DITC" < "$SRC" > "$LL"
clang -O2 -Wno-override-module -x ir -c "$LL" -o "$OBJ"

cat > "$HARNESS" << 'EOF'
#include <stdio.h>
#include <stdlib.h>

/* os_wm_v2 (f110..f119) */
extern int dit_f110(int, int, int, int); /* wm2_new(screen_w, screen_h) */
extern int dit_f111(int, int, int, int); /* wm2_focus(wm, handle) */
extern int dit_f112(int, int, int, int); /* wm2_get_z(wm, rank) */
extern int dit_f113(int, int, int, int); /* wm2_set_space(wm, space) */
extern int dit_f114(int, int, int, int); /* wm2_set_win_space(wm, handle, space) */
extern int dit_f115(int, int, int, int); /* wm2_move(wm, handle, x, y) */
extern int dit_f116(int, int, int, int); /* wm2_resize(wm, handle, w, h) */
extern int dit_f117(int, int, int, int); /* wm2_set_state(wm, handle, state) */
extern int dit_f118(int, int, int, int); /* wm2_hit_test(wm, px, py) */
extern int dit_f119(int, int, int, int); /* wm2_get_prop(wm, handle, prop) */

/* os_clipboard (f120..f126) */
extern int dit_f120(int, int, int, int); /* clip_copy(id, len) */
extern int dit_f121(int, int, int, int); /* clip_paste() */
extern int dit_f122(int, int, int, int); /* clip_clear() */
extern int dit_f123(int, int, int, int); /* clip_has_data() */
extern int dit_f124(int, int, int, int); /* clip_undo_push(len) */
extern int dit_f125(int, int, int, int); /* clip_undo_pop() */
extern int dit_f126(int, int, int, int); /* clip_redo_pop() */

/* os_spotlight (f127..f131) */
extern int dit_f127(int, int, int, int); /* spot_score(prefix, recency, cat, count) */
extern int dit_f128(int, int, int, int); /* spot_ring_new(cap) */
extern int dit_f129(int, int, int, int); /* spot_ring_push(ring, app_id) */
extern int dit_f130(int, int, int, int); /* spot_ring_get(ring, age) */
extern int dit_f131(int, int, int, int); /* spot_ring_contains(ring, app_id) */

static int checks = 0;
static int fails = 0;

static void check_eq(const char *label, int got, int want) {
  checks++;
  if (got != want) {
    fprintf(stderr, "FAIL [%s]: got %d, want %d\n", label, got, want);
    fails++;
  }
}

int main(void) {
  /* --- 1. os_wm_v2 (f110..f119) --- */
  int wm = dit_f110(1280, 720, 0, 0);
  check_eq("wm2 initial z0", dit_f112(wm, 0, 0, 0), 0);
  check_eq("wm2 initial z3", dit_f112(wm, 3, 0, 0), 3);
  check_eq("wm2 get_z oob", dit_f112(wm, 4, 0, 0), -1);
  check_eq("wm2 focus invalid", dit_f111(wm, 9, 0, 0), -1);

  /* Focus window 2 -> z=[2,0,1,3] */
  check_eq("wm2 focus 2", dit_f111(wm, 2, 0, 0), 2);
  check_eq("wm2 z0==2", dit_f112(wm, 0, 0, 0), 2);
  check_eq("wm2 z1==0", dit_f112(wm, 1, 0, 0), 0);
  check_eq("wm2 z2==1", dit_f112(wm, 2, 0, 0), 1);
  check_eq("wm2 z3==3", dit_f112(wm, 3, 0, 0), 3);

  /* Focus window 3 -> z=[3,2,0,1] */
  check_eq("wm2 focus 3", dit_f111(wm, 3, 0, 0), 3);
  check_eq("wm2 z0==3", dit_f112(wm, 0, 0, 0), 3);
  check_eq("wm2 z3==1", dit_f112(wm, 3, 0, 0), 1);

  /* Space clamping */
  check_eq("wm2 space clamp low", dit_f113(wm, -5, 0, 0), 0);
  check_eq("wm2 space clamp high", dit_f113(wm, 9, 0, 0), 3);
  check_eq("wm2 space set 0", dit_f113(wm, 0, 0, 0), 0);
  check_eq("wm2 win space invalid", dit_f114(wm, -1, 2, 0), -1);
  check_eq("wm2 win1 space 1", dit_f114(wm, 1, 1, 0), 1);

  /* Resize minimum clamping & drag clamping */
  check_eq("wm2 resize min clamp ok", dit_f116(wm, 0, 40, 20), 1);
  check_eq("wm2 win0 min w=120", dit_f119(wm, 0, 2, 0), 120);
  check_eq("wm2 win0 min h=80", dit_f119(wm, 0, 3, 0), 80);

  check_eq("wm2 resize win0 400x300", dit_f116(wm, 0, 400, 300), 1);
  check_eq("wm2 move win0 clamp neg", dit_f115(wm, 0, -50, -30), 1);
  check_eq("wm2 win0 x clamped 0", dit_f119(wm, 0, 0, 0), 0);
  check_eq("wm2 win0 y clamped 0", dit_f119(wm, 0, 1, 0), 0);
  check_eq("wm2 move win0 clamp max", dit_f115(wm, 0, 2000, 2000), 1);
  check_eq("wm2 win0 x clamped 880", dit_f119(wm, 0, 0, 0), 880);
  check_eq("wm2 win0 y clamped 420", dit_f119(wm, 0, 1, 0), 420);

  /* Maximize -> Restore preserves saved geometry */
  check_eq("wm2 move win0 100,120", dit_f115(wm, 0, 100, 120), 1);
  check_eq("wm2 maximize win0", dit_f117(wm, 0, 2, 0), 2);
  check_eq("wm2 max w==1280", dit_f119(wm, 0, 2, 0), 1280);
  check_eq("wm2 max h==720", dit_f119(wm, 0, 3, 0), 720);
  check_eq("wm2 restore win0", dit_f117(wm, 0, 0, 0), 0);
  check_eq("wm2 restored x==100", dit_f119(wm, 0, 0, 0), 100);
  check_eq("wm2 restored y==120", dit_f119(wm, 0, 1, 0), 120);
  check_eq("wm2 restored w==400", dit_f119(wm, 0, 2, 0), 400);
  check_eq("wm2 restored h==300", dit_f119(wm, 0, 3, 0), 300);

  /* Hit-test with z-order, minimize, and space isolation */
  check_eq("wm2 resize win2 300x200", dit_f116(wm, 2, 300, 200), 1);
  check_eq("wm2 move win2 200,150", dit_f115(wm, 2, 200, 150), 1);
  check_eq("wm2 focus win2 over win0", dit_f111(wm, 2, 0, 0), 2);
  check_eq("wm2 hit overlap -> win2", dit_f118(wm, 250, 200, 0), 2);
  check_eq("wm2 minimize win2", dit_f117(wm, 2, 1, 0), 1);
  check_eq("wm2 hit skips min -> win0", dit_f118(wm, 250, 200, 0), 0);
  check_eq("wm2 hit empty -> -1", dit_f118(wm, 10, 10, 0), -1);

  /* --- 2. os_clipboard (f120..f126) --- */
  check_eq("clip initial empty", dit_f123(0, 0, 0, 0), 0);
  check_eq("clip paste empty -> -1", dit_f121(0, 0, 0, 0), -1);
  check_eq("clip copy neg len -> -1", dit_f120(1, -1, 0, 0), -1);
  check_eq("clip copy huge len -> -1", dit_f120(1, 5000, 0, 0), -1);
  check_eq("clip copy valid len 128", dit_f120(42, 128, 0, 0), 128);
  check_eq("clip has_data==1", dit_f123(0, 0, 0, 0), 1);
  check_eq("clip paste==128", dit_f121(0, 0, 0, 0), 128);
  check_eq("clip clear==0", dit_f122(0, 0, 0, 0), 0);
  check_eq("clip has_data after clear", dit_f123(0, 0, 0, 0), 0);

  /* Undo/redo stack depth guards */
  check_eq("undo pop empty -> -1", dit_f125(0, 0, 0, 0), -1);
  check_eq("redo pop empty -> -1", dit_f126(0, 0, 0, 0), -1);
  check_eq("undo push neg -> -1", dit_f124(-5, 0, 0, 0), -1);
  check_eq("undo push oversized -> -1", dit_f124(9999, 0, 0, 0), -1);
  check_eq("undo push 1", dit_f124(10, 0, 0, 0), 1);
  check_eq("undo push 2", dit_f124(20, 0, 0, 0), 2);
  check_eq("undo pop -> depth 1", dit_f125(0, 0, 0, 0), 1);
  check_eq("redo pop -> depth 0", dit_f126(0, 0, 0, 0), 0);
  for (int i = 0; i < 20; i++) {
    dit_f124(16, 0, 0, 0);
  }
  check_eq("undo depth capped at 16", dit_f124(16, 0, 0, 0), 16);

  /* --- 3. os_spotlight (f127..f131) --- */
  /* Exact(1000) + recency 0(300) + App(200) + count 10(50) = 1550 */
  check_eq("spot exact app recent", dit_f127(2, 0, 1, 10), 1550);
  /* Prefix(500) + recency 50(150) + File(100) + count 2(10) = 760 */
  check_eq("spot prefix file", dit_f127(1, 50, 3, 2), 760);
  /* No prefix(0) + clamped recency 200(0) + Setting(80) + clamped count 99(100) = 180 */
  check_eq("spot clamped scoring", dit_f127(0, 200, 4, 99), 180);

  /* Ring tracker with cap=3 */
  int ring = dit_f128(3, 0, 0, 0);
  check_eq("spot ring empty get", dit_f130(ring, 0, 0, 0), -1);
  check_eq("spot ring push 10", dit_f129(ring, 10, 0, 0), 1);
  check_eq("spot ring push 20", dit_f129(ring, 20, 0, 0), 2);
  check_eq("spot ring push 30", dit_f129(ring, 30, 0, 0), 3);
  check_eq("spot ring push 40 wraps", dit_f129(ring, 40, 0, 0), 3);
  check_eq("spot ring newest==40", dit_f130(ring, 0, 0, 0), 40);
  check_eq("spot ring age1==30", dit_f130(ring, 1, 0, 0), 30);
  check_eq("spot ring age2==20", dit_f130(ring, 2, 0, 0), 20);
  check_eq("spot ring age3 oob", dit_f130(ring, 3, 0, 0), -1);
  check_eq("spot ring contains 30 -> age 1", dit_f131(ring, 30, 0, 0), 1);
  check_eq("spot ring evicted 10 -> -1", dit_f131(ring, 10, 0, 0), -1);

  if (fails > 0) {
    fprintf(stderr, "FAILED: %d/%d assertions failed\n", fails, checks);
    return 1;
  }
  printf("OK: gui_v7 passed (%d/%d assertions)\n", checks, checks);
  return 0;
}
EOF

clang -O2 "$HARNESS" "$OBJ" -o "$BIN"
"$BIN"
