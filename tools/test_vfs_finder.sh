#!/usr/bin/env bash
# Compiles src/fs/os_vfs_finder.dt with ../Dit/build/ditc and runs 35+ concrete C assertions.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIT_DIR="${DIT_DIR:-$ROOT/../Dit}"
SRC="$ROOT/src/fs/os_vfs_finder.dt"
WORK="$ROOT/build/vfs_finder_test"
mkdir -p "$WORK"

DITC="$DIT_DIR/build/ditc"
if [[ ! -x "$DITC" ]]; then
  if [[ -f "$DIT_DIR/compiler/ditc.ll" ]]; then
    mkdir -p "$DIT_DIR/build"
    clang -O3 -Wno-override-module -x ir "$DIT_DIR/compiler/ditc.ll" -o "$DITC"
  else
    echo "error: ditc not found at $DITC" >&2
    exit 1
  fi
fi

CLEAN_DT="$WORK/os_vfs_finder.clean.dt"
IR="$WORK/os_vfs_finder.ll"
OBJ="$WORK/os_vfs_finder.o"
TEST_C="$WORK/test_vfs_finder.c"
BIN="$WORK/test_vfs_finder"

grep -vE '^\s*(#|$)' "$SRC" > "$CLEAN_DT"
"$DITC" < "$CLEAN_DT" > "$IR"
clang -O1 -Wno-override-module -x ir -c "$IR" -o "$OBJ"

cat > "$TEST_C" <<'EOF'
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

extern int32_t dit_f140(int32_t parent_id, int32_t node_type, int32_t size_bytes, int32_t name_hash); /* create */
extern int32_t dit_f141(int32_t node_id, int32_t new_name_hash);                                       /* rename */
extern int32_t dit_f142(int32_t node_id, int32_t new_parent_id);                                       /* move */
extern int32_t dit_f143(int32_t node_id);                                                              /* soft_delete */
extern int32_t dit_f144(int32_t node_id);                                                              /* restore */
extern int32_t dit_f145(void);                                                                         /* empty_trash */
extern int32_t dit_f146(int32_t node_id, int32_t dst_parent_id);                                       /* copy_check */
extern int32_t dit_f147(int32_t file_type_id);                                                         /* open_handler */
extern int32_t dit_f148(int32_t folder_id);                                                            /* count_in_folder */
extern int32_t dit_f149(void);                                                                         /* trash_count */

static int g_pass = 0;
static int g_fail = 0;

static void check_eq(const char *name, int32_t got, int32_t exp) {
    if (got == exp) {
        g_pass++;
    } else {
        fprintf(stderr, "FAIL: %s (got=%d expected=%d)\n", name, got, exp);
        g_fail++;
    }
}

int main(void) {
    /* 1. Initial state before any creation */
    check_eq("init_trash_count_zero", dit_f149(), 0);
    check_eq("init_root_count_zero", dit_f148(0), 0);
    check_eq("init_empty_trash_zero", dit_f145(), 0);
    check_eq("init_count_invalid_neg", dit_f148(-1), -1);
    check_eq("init_count_invalid_oob", dit_f148(64), -1);

    /* 2. open_handler mappings (0=dir, 1=elf, 2=ditp, 3=json, 4=log, 5=txt, 6=dev) */
    check_eq("open_dir", dit_f147(0), 1);
    check_eq("open_elf", dit_f147(1), 10);
    check_eq("open_ditp", dit_f147(2), 20);
    check_eq("open_json", dit_f147(3), 30);
    check_eq("open_log", dit_f147(4), 40);
    check_eq("open_txt", dit_f147(5), 50);
    check_eq("open_dev", dit_f147(6), 60);
    check_eq("open_unknown_pos", dit_f147(99), -1);
    check_eq("open_unknown_neg", dit_f147(-1), -1);

    /* 3. Create folders and files under root (id=0) */
    int32_t d_docs = dit_f140(0, 0, 0, 100);       /* /docs */
    check_eq("create_docs_id1", d_docs, 1);
    int32_t d_apps = dit_f140(0, 0, 0, 200);       /* /apps */
    check_eq("create_apps_id2", d_apps, 2);
    int32_t d_sub = dit_f140(d_docs, 0, 0, 300);   /* /docs/sub */
    check_eq("create_sub_id3", d_sub, 3);
    int32_t f_note = dit_f140(d_docs, 5, 1024, 400); /* /docs/note.txt */
    check_eq("create_note_id4", f_note, 4);
    int32_t f_app = dit_f140(d_apps, 2, 4096, 500);  /* /apps/calc.ditp */
    check_eq("create_app_id5", f_app, 5);

    /* 4. Create guards: bad parent, non-dir parent, bad type, neg size, empty name, dup name, quota */
    check_eq("create_bad_parent", dit_f140(99, 5, 10, 601), -1);
    check_eq("create_parent_is_file", dit_f140(f_note, 5, 10, 602), -1);
    check_eq("create_bad_type", dit_f140(0, 9, 10, 603), -2);
    check_eq("create_neg_size", dit_f140(0, 5, -5, 604), -2);
    check_eq("create_empty_name", dit_f140(0, 5, 10, 0), -2);
    check_eq("create_dup_name", dit_f140(d_docs, 5, 10, 400), -5);
    check_eq("create_quota_exceeded", dit_f140(0, 1, 70000, 605), -3);

    /* 5. Folder counts */
    check_eq("count_root", dit_f148(0), 2);
    check_eq("count_docs", dit_f148(d_docs), 2);
    check_eq("count_apps", dit_f148(d_apps), 1);
    check_eq("count_sub", dit_f148(d_sub), 0);

    /* 6. Rename & guards */
    check_eq("rename_root_blocked", dit_f141(0, 999), -1);
    check_eq("rename_empty_blocked", dit_f141(f_note, 0), -2);
    check_eq("rename_collision_blocked", dit_f141(f_note, 300), -5); /* collides with /docs/sub */
    check_eq("rename_self_noop_ok", dit_f141(f_note, 400), 1);
    check_eq("rename_note_ok", dit_f141(f_note, 401), 1);

    /* 7. Move & cycle guards */
    check_eq("move_root_blocked", dit_f142(0, d_apps), -1);
    check_eq("move_into_file_blocked", dit_f142(f_app, f_note), -2);
    check_eq("move_self_cycle_blocked", dit_f142(d_docs, d_docs), -3);
    check_eq("move_descendant_cycle_blocked", dit_f142(d_docs, d_sub), -3);
    check_eq("move_note_to_sub_ok", dit_f142(f_note, d_sub), 1);
    check_eq("count_docs_after_move", dit_f148(d_docs), 1);
    check_eq("count_sub_after_move", dit_f148(d_sub), 1);

    /* 8. copy_check */
    check_eq("copy_check_ok", dit_f146(f_note, d_apps), 1);
    check_eq("copy_check_dup_blocked", dit_f146(f_note, d_sub), -5);
    check_eq("copy_check_to_file_blocked", dit_f146(f_note, f_app), -2);

    /* 9. Soft delete (Trash) & restore (Undo) */
    check_eq("delete_root_blocked", dit_f143(0), -1);
    check_eq("delete_nonempty_dir_blocked", dit_f143(d_docs), -2);
    check_eq("delete_note_ok", dit_f143(f_note), 1);
    check_eq("trash_count_one", dit_f149(), 1);
    check_eq("count_sub_after_delete", dit_f148(d_sub), 0);
    check_eq("restore_note_ok", dit_f144(f_note), d_sub);
    check_eq("trash_count_after_restore", dit_f149(), 0);
    check_eq("count_sub_after_restore", dit_f148(d_sub), 1);

    /* 10. Quota retention while in Trash & reclaim on empty_trash */
    int32_t f_big = dit_f140(0, 1, 55000, 777); /* 1024 + 4096 + 55000 = 60120 <= 65536 */
    check_eq("create_big_ok", f_big, 6);
    check_eq("delete_big_ok", dit_f143(f_big), 1);
    check_eq("quota_still_held_in_trash", dit_f140(0, 1, 10000, 888), -3);
    check_eq("empty_trash_purged_one", dit_f145(), 1);
    check_eq("trash_count_zero_after_empty", dit_f149(), 0);
    int32_t f_after = dit_f140(0, 1, 10000, 888); /* quota reclaimed! */
    check_eq("create_after_empty_trash_ok", f_after > 0 ? 1 : 0, 1);

    if (g_fail != 0) {
        fprintf(stderr, "FAILED: %d/%d assertions failed\n", g_fail, g_pass + g_fail);
        return 1;
    }
    printf("OK: %d/%d Finder VFS assertions passed\n", g_pass, g_pass);
    return 0;
}
EOF

clang -O1 -Wall -Wextra "$TEST_C" "$OBJ" -o "$BIN"
"$BIN"
