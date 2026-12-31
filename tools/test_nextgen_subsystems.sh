#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIT_DIR="${DIT_DIR:-$ROOT/../Dit}"
BUILD="$ROOT/build/test_nextgen"
mkdir -p "$BUILD"

DITC="$DIT_DIR/build/ditc"
if [[ ! -x "$DITC" ]]; then
  mkdir -p "$DIT_DIR/build"
  clang -O3 -Wno-override-module -x ir "$DIT_DIR/compiler/ditc.ll" -o "$DITC"
fi

cat "$ROOT/src/fs/os_fat32_mini.dt" \
    "$ROOT/src/ui/os_utf8_bidi.dt" \
    "$ROOT/src/net/os_browser_audio.dt" \
    "$ROOT/src/ui/os_hidpi.dt" \
  | grep -vE '^\s*(#|$)' | "$DITC" > "$BUILD/raw.ll"

sed -e "s/4096/65536/g" "$DIT_DIR/compiler/dit_nostd.ll" > "$BUILD/mods.ll"
awk '
  /^define i32 @dit_f[0-9]+/ { keep=1 }
  keep { gsub(/, !tbaa ![0-9]+/, ""); print }
  keep && /^\}/ { keep=0; print "" }
' "$BUILD/raw.ll" >> "$BUILD/mods.ll"

cat > "$BUILD/test_main.c" <<'EOF'
#include <stdio.h>
#include <stdint.h>

extern int32_t dit_f150(int32_t, int32_t, int32_t, int32_t);
extern int32_t dit_f151(int32_t, int32_t, int32_t);
extern int32_t dit_f152(int32_t, int32_t, int32_t);
extern int32_t dit_f153(int32_t);
extern int32_t dit_f154(int32_t);
extern int32_t dit_f155(void);
extern int32_t dit_f156(int32_t, int32_t);
extern int32_t dit_f157(int32_t);

extern int32_t dit_f160(int32_t);
extern int32_t dit_f161(int32_t, int32_t);
extern int32_t dit_f162(int32_t, int32_t, int32_t);
extern int32_t dit_f163(int32_t, int32_t, int32_t, int32_t);
extern int32_t dit_f164(int32_t);
extern int32_t dit_f165(int32_t);
extern int32_t dit_f166(int32_t);

extern int32_t dit_f170(int32_t);
extern int32_t dit_f171(int32_t, int32_t, int32_t);
extern int32_t dit_f172(int32_t);
extern int32_t dit_f173(int32_t);
extern int32_t dit_f174(int32_t, int32_t);
extern int32_t dit_f175(int32_t);
extern int32_t dit_f176(int32_t);

extern int32_t dit_f180(int32_t);
extern int32_t dit_f181(int32_t);
extern int32_t dit_f182(int32_t, int32_t);
extern int32_t dit_f183(int32_t, int32_t);
extern int32_t dit_f184(int32_t, int32_t, int32_t, int32_t);
extern int32_t dit_f185(int32_t, int32_t);
extern int32_t dit_f186(int32_t);
extern int32_t dit_f187(int32_t);

static int pass = 0, fail = 0;
#define CHECK(name, expr, want) do { \
  int32_t got = (expr); \
  if (got == (want)) { pass++; } \
  else { fail++; printf("FAIL %s: got=%d want=%d\n", name, got, (want)); } \
} while (0)

int main(void) {
  /* 1. FAT32-mini */
  CHECK("fat_bpb_ok_512", dit_f150(512, 8, 2, 1024), 1);
  CHECK("fat_bpb_ok_4k",  dit_f150(4096, 1, 2, 64), 1);
  CHECK("fat_bpb_bad_sec", dit_f150(500, 8, 2, 1024), 0);
  CHECK("fat_bpb_bad_np2", dit_f150(512, 3, 2, 1024), 0);
  CHECK("fat_first_data",  dit_f151(32, 2, 100), 232);
  CHECK("fat_clus_lba2",   dit_f152(2, 232, 8), 232);
  CHECK("fat_clus_lba5",   dit_f152(5, 232, 8), 256);
  CHECK("fat_clus_bad",    dit_f152(1, 232, 8), -1);
  CHECK("fat_is_eoc_yes",  dit_f153(0x0FFFFFFF), 1);
  CHECK("fat_is_eoc_no",   dit_f153(5), 0);
  CHECK("fat_init",        dit_f154(16), 16);
  int32_t c1 = dit_f155();
  int32_t c2 = dit_f155();
  CHECK("fat_alloc_c1",    c1, 2);
  CHECK("fat_alloc_c2",    c2, 3);
  CHECK("fat_link",        dit_f156(c1, c2), 1);
  CHECK("fat_next_c1",     dit_f157(c1), c2);
  CHECK("fat_next_c2_eoc", dit_f153(dit_f157(c2)), 1);

  /* 2. UTF-8 & shaping */
  CHECK("utf8_len_ascii",  dit_f160('A'), 1);
  CHECK("utf8_len_cont",   dit_f160(0x80), -1);
  CHECK("utf8_len_2",      dit_f160(0xC3), 2);
  CHECK("utf8_len_3",      dit_f160(0xE2), 3);
  CHECK("utf8_len_4",      dit_f160(0xF0), 4);
  CHECK("utf8_len_bad",    dit_f160(0xFE), -1);
  CHECK("utf8_dec2_e_ac",  dit_f161(0xC3, 0xA9), 0x00E9);
  CHECK("utf8_dec2_bad",   dit_f161(0xC0, 0xAF), -1);
  CHECK("utf8_dec3_euro",  dit_f162(0xE2, 0x82, 0xAC), 0x20AC);
  CHECK("utf8_dec3_surr",  dit_f162(0xED, 0xA0, 0x80), -1);
  CHECK("utf8_dec4_smile", dit_f163(0xF0, 0x9F, 0x98, 0x80), 0x1F600);
  CHECK("utf8_dec4_high",  dit_f163(0xF4, 0x90, 0x80, 0x80), -1);
  CHECK("width_ctrl",      dit_f164(0x0A), 0);
  CHECK("width_ascii",     dit_f164('A'), 1);
  CHECK("width_cjk",       dit_f164(0x4E2D), 2);
  CHECK("width_emoji",     dit_f164(0x1F600), 2);
  CHECK("rtl_hebrew",      dit_f165(0x05D0), 1);
  CHECK("rtl_arabic",      dit_f165(0x0627), 1);
  CHECK("rtl_ascii",       dit_f165('Z'), 0);
  CHECK("comb_acute",      dit_f166(0x0301), 1);
  CHECK("comb_ascii",      dit_f166('a'), 0);

  /* 3. Browser tokenizer & PCM Audio */
  CHECK("http_200",        dit_f170(200), 2);
  CHECK("http_404",        dit_f170(404), 4);
  CHECK("http_bad",        dit_f170(99), -1);
  CHECK("tag_title",       dit_f171('t', 'i', 't'), 1);
  CHECK("tag_h1",          dit_f171('h', '1', 0), 2);
  CHECK("tag_p",           dit_f171('p', 0, 0), 3);
  CHECK("tag_a",           dit_f171('a', 0, 0), 4);
  CHECK("tag_div",         dit_f171('d', 'i', 'v'), 5);
  CHECK("tag_br",          dit_f171('b', 'r', 0), 6);
  CHECK("tag_unk",         dit_f171('x', 'y', 'z'), 0);
  CHECK("ws_sp",           dit_f172(' '), 1);
  CHECK("ws_lf",           dit_f172('\n'), 1);
  CHECK("ws_a",            dit_f172('a'), 0);
  CHECK("aud_clamp_hi",    dit_f173(40000), 32767);
  CHECK("aud_clamp_lo",    dit_f173(-40000), -32768);
  CHECK("aud_mix_sat",     dit_f174(25000, 20000), 32767);
  CHECK("aud_mix_ok",      dit_f174(1000, -400), 600);
  CHECK("aud_ring_init",   dit_f175(16), 16);
  CHECK("aud_ring_p1",     dit_f176(1234), 1);
  CHECK("aud_ring_p2",     dit_f176(50000), 2);

  /* 4. HiDPI & GPU tiling */
  CHECK("disp_w_xga",      dit_f180(1), 1024);
  CHECK("disp_h_xga",      dit_f181(1), 768);
  CHECK("disp_w_fhd",      dit_f180(3), 1920);
  CHECK("disp_h_fhd",      dit_f181(3), 1080);
  CHECK("disp_fb_xga",     dit_f182(1024, 768), 3145728);
  CHECK("disp_scale_2x",   dit_f183(320, 200), 640);
  CHECK("disp_scale_15x",  dit_f183(100, 150), 150);
  CHECK("disp_dirty_ok",   dit_f184(10, 20, 50, 60), 1600);
  CHECK("disp_dirty_inv",  dit_f184(50, 60, 10, 20), 0);
  CHECK("disp_tiles_xga",  dit_f185(1024, 768), 192);
  /* MacBook Pro M1 Retina modes (13", 14", 16") */
  CHECK("mbp13_w",         dit_f180(4), 2560);
  CHECK("mbp13_h",         dit_f181(4), 1600);
  CHECK("mbp13_fb",        dit_f182(2560, 1600), 16384000);
  CHECK("mbp13_scale",     dit_f186(4), 200);
  CHECK("mbp13_log_w",     dit_f187(4), 1280);
  CHECK("mbp13_tiles",     dit_f185(2560, 1600), 1000);
  CHECK("mbp14_w",         dit_f180(5), 3024);
  CHECK("mbp14_h",         dit_f181(5), 1964);
  CHECK("mbp14_fb",        dit_f182(3024, 1964), 23756544);
  CHECK("mbp14_scale",     dit_f186(5), 200);
  CHECK("mbp14_log_w",     dit_f187(5), 1512);
  CHECK("mbp14_tiles",     dit_f185(3024, 1964), 1488);
  CHECK("mbp16_w",         dit_f180(6), 3456);
  CHECK("mbp16_h",         dit_f181(6), 2234);
  CHECK("mbp16_fb",        dit_f182(3456, 2234), 30882816);
  CHECK("mbp16_scale",     dit_f186(6), 200);
  CHECK("mbp16_log_w",     dit_f187(6), 1728);
  CHECK("mbp16_tiles",     dit_f185(3456, 2234), 1890);

  printf("nextgen_subsystems: %d/%d assertions passed (fail=%d)\n", pass, pass + fail, fail);
  return fail ? 1 : 0;
}
EOF

clang -O2 -Wno-override-module "$BUILD/mods.ll" "$BUILD/test_main.c" -o "$BUILD/test_nextgen"
"$BUILD/test_nextgen"
