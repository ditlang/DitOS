#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIT_DIR="${DIT_DIR:-$ROOT/../Dit}"
OUT_DIR="$ROOT/build/profiles"
mkdir -p "$OUT_DIR"

if [[ $# -lt 1 ]]; then
  echo "usage: $0 <all|iot|server|mobile|desktop|custom> [arch] [--features f1,f2,...] [--slots N]" >&2
  exit 2
fi

PROFILE="$1"
shift

ARCH=""
CUSTOM_FEATURES=""
SLOTS=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --features)
      CUSTOM_FEATURES="${2:?--features requires comma-separated module list}"
      shift 2
      ;;
    --slots)
      SLOTS="${2:?--slots requires integer slot count (each slot = 4 bytes)}"
      shift 2
      ;;
    *)
      if [[ -z "$ARCH" ]]; then
        ARCH="$1"
        shift
      else
        echo "error: unknown argument '$1'" >&2
        exit 2
      fi
      ;;
  esac
done

MODULES=""
if [[ "$PROFILE" == "custom" ]]; then
  MODULES="core,sched,mem,hal,arch"
  if [[ -n "$CUSTOM_FEATURES" ]]; then
    MODULES="${MODULES},${CUSTOM_FEATURES}"
  fi
  ARCH="${ARCH:-rv32imc}"
  SLOTS="${SLOTS:-256}"
else
  CONF="$ROOT/profiles/${PROFILE}.conf"
  if [[ ! -f "$CONF" ]]; then
    echo "error: unknown profile '$PROFILE' (expected iot|server|mobile|desktop|custom)" >&2
    exit 2
  fi
  # shellcheck disable=SC1090
  source "$CONF"
  ARCH="${ARCH:-$DEFAULT_ARCH}"
  SLOTS="${SLOTS:-${DEFAULT_SLOTS:-256}}"
  if [[ -n "$CUSTOM_FEATURES" ]]; then
    MODULES="${MODULES},${CUSTOM_FEATURES}"
  fi
fi

# Resolve arch triple
EXTRA=""
case "$ARCH" in
  rv32im)     TRIPLE="riscv32-unknown-elf"; EXTRA="-march=rv32im -mabi=ilp32" ;;
  rv32imc)    TRIPLE="riscv32-unknown-elf"; EXTRA="-march=rv32imc -mabi=ilp32" ;;
  rv64gc)     TRIPLE="riscv64-unknown-elf"; EXTRA="-march=rv64gc -mabi=lp64d" ;;
  aarch64)    TRIPLE="aarch64-none-elf" ;;
  thumbv7em)  TRIPLE="thumbv7em-none-eabihf" ;;
  thumbv6m)   TRIPLE="thumbv6m-none-eabi" ;;
  x86_64)     TRIPLE="x86_64-none-elf" ;;
  i686)       TRIPLE="i686-none-elf" ;;
  *) echo "error: unsupported arch '$ARCH'" >&2; exit 2 ;;
esac

DITC="$DIT_DIR/build/ditc"
if [[ ! -x "$DITC" ]]; then
  mkdir -p "$DIT_DIR/build"
  clang -O3 -Wno-override-module -x ir "$DIT_DIR/compiler/ditc.ll" -o "$DITC"
fi

COMBINED_DT="$OUT_DIR/ditos_${PROFILE}_${ARCH}.dt"
RAW_LL="$OUT_DIR/ditos_${PROFILE}_${ARCH}_raw.ll"
NOSTD_LL="$OUT_DIR/ditos_${PROFILE}_${ARCH}_nostd.ll"
OUT_OBJ="$OUT_DIR/ditos_${PROFILE}_${ARCH}.o"

# Assemble only selected pure-Dit modules (with automatic dependency resolution)
RESOLVED=$(python3 - "$ROOT" "$MODULES" "$COMBINED_DT" <<'PY'
import os, sys

root, req_str, out_dt = sys.argv[1], sys.argv[2], sys.argv[3]

MOD_FILES = {
    "core":           "src/kernel/os_core.dt",
    "sched":          "src/kernel/os_sched.dt",
    "mem":            "src/kernel/os_mem.dt",
    "hal":            "src/hal/os_hal.dt",
    "arch":           "src/hal/os_arch.dt",
    "ipc":            "src/ipc/os_ipc.dt",
    "cap":            "src/ipc/os_cap.dt",
    "vfs":            "src/fs/os_vfs.dt",
    "blk":            "src/fs/os_blk.dt",
    "shell":          "src/shell/os_shell.dt",
    "ui":             "src/shell/os_ui_bridge.dt",
    "agent":          "src/agent/os_agent.dt",
    "agent_proto":    "src/agent/os_agent_proto.dt",
    "agent_dispatch": "src/agent/os_agent_dispatch.dt",
    "agent_infer":    "src/agent/os_agent_infer.dt",
    "drv":            "src/drivers/os_drv.dt",
    "mmu":            "src/kernel/os_mmu.dt",
    "smp":            "src/kernel/os_smp.dt",
    "tcpip":          "src/net/os_tcpip.dt",
    "net_pkt":        "src/net/os_net_pkt.dt",
    "virtq":          "src/drivers/os_virtq.dt",
    "power":          "src/kernel/os_power.dt",
    "sec":            "src/security/os_sec.dt",
    "http":           "src/net/os_http.dt",
    "tls":            "src/security/os_tls_state.dt",
    "agent_llm":      "src/agent/os_agent_llm.dt",
    "hw_cfg":         "src/kernel/os_hw_cfg.dt",
    "crypto":         "src/security/os_crypto.dt",
    "dma":            "src/drivers/os_dma.dt",
    "fb":             "src/drivers/os_fb.dt",
    "slm":            "src/agent/os_slm.dt",
    "uart":           "src/drivers/os_uart.dt",
    "timer":          "src/drivers/os_timer.dt",
    "input":          "src/drivers/os_input.dt",
    "sensor":         "src/drivers/os_sensor.dt",
    "net_drv":        "src/drivers/os_net_drv.dt",
    "blk_drv":        "src/drivers/os_blk_drv.dt",
    "display":        "src/drivers/os_display.dt",
    "audio":          "src/drivers/os_audio.dt",
    "camera":         "src/drivers/os_camera.dt",
    "wifi":           "src/drivers/os_wifi.dt",
    "bt":             "src/drivers/os_bt.dt",
    "cellular":       "src/drivers/os_cellular.dt",
    "battery":        "src/drivers/os_battery.dt",
    "gnss":           "src/drivers/os_gnss.dt",
    "nfc":            "src/drivers/os_nfc.dt",
    "haptics":        "src/drivers/os_haptics.dt",
    "biometric":      "src/drivers/os_biometric.dt",
    "thermal":        "src/drivers/os_thermal.dt",
    "mmio_bind":      "src/drivers/os_mmio_bind.dt",
    "compositor":     "src/ui/os_compositor.dt",
}

DEPS = {
    "agent_dispatch": ["agent", "agent_proto", "cap"],
    "ui": ["shell"],
}

order = []
seen = set()

def add(mod):
    mod = mod.strip()
    if not mod or mod in seen:
        return
    if mod not in MOD_FILES:
        print(f"error: unknown module '{mod}'", file=sys.stderr)
        sys.exit(2)
    for d in DEPS.get(mod, []):
        add(d)
    seen.add(mod)
    order.append(mod)

for m in req_str.split(","):
    add(m)

lines = []
for m in order:
    path = os.path.join(root, MOD_FILES[m])
    with open(path, "r", encoding="utf-8") as f:
        for raw in f:
            s = raw.strip()
            if not s or s.startswith("#") or s.startswith(";;"):
                continue
            lines.append(s)

with open(out_dt, "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")

print(",".join(order))
PY
)

"$DITC" < "$COMBINED_DT" > "$RAW_LL"
sed -e "s/4096/${SLOTS}/g" -e "s/alwaysinline/noinline/g" "$DIT_DIR/compiler/dit_nostd.ll" > "$NOSTD_LL"
awk '
  /^define i32 @dit_f[0-9]+/ { keep=1 }
  keep { gsub(/, !tbaa ![0-9]+/, ""); print }
  keep && /^\}/ { keep=0; print "" }
' "$RAW_LL" >> "$NOSTD_LL"

# shellcheck disable=SC2086
clang --target="$TRIPLE" $EXTRA -ffreestanding -nostdlib -Oz \
  -ffunction-sections -fdata-sections -Wno-override-module -c -x ir "$NOSTD_LL" -o "$OUT_OBJ"

RAM_BYTES=$((SLOTS * 4))
SIZE=$(wc -c < "$OUT_OBJ" | tr -d ' ')
echo "[ok] profile=${PROFILE} arch=${ARCH} file=${SIZE}B sram=${RAM_BYTES}B (${SLOTS} slots)"
echo "     modules: ${RESOLVED}"
echo "     output:  ${OUT_OBJ}"
