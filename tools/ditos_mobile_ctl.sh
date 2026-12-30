#!/usr/bin/env bash
# DitOS Mobile Control Suite (Android-style CLI tools: adb, logcat, dumpsys, pm, am, getprop, setprop, wm, svc, fastboot, bugreport)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="$ROOT/profiles/mobile_drivers.manifest"
PROPS="$ROOT/build/mobile.props"
mkdir -p "$ROOT/build"

ensure_props() {
  if [[ ! -f "$PROPS" ]]; then
    cat > "$PROPS" <<'EOF'
ro.product.os=DitOS
ro.product.name=ditos_mobile
ro.build.version.release=0.4.0-rc1
ro.product.cpu.abi=arm64-v8a
ro.ditos.profile=mobile
persist.sys.wm.size=1080x2400
persist.sys.wm.density=420
sys.svc.wifi=1
sys.svc.bt=1
sys.svc.data=1
sys.svc.nfc=0
sys.svc.power=1
EOF
  fi
}

get_prop() {
  ensure_props
  local key="$1"
  grep -E "^${key}=" "$PROPS" | tail -n 1 | cut -d= -f2- || true
}

set_prop() {
  ensure_props
  local key="$1" val="$2"
  if grep -qE "^${key}=" "$PROPS"; then
    python3 - "$PROPS" "$key" "$val" <<'PY'
import sys
path, k, v = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path, "r", encoding="utf-8") as f:
    lines = f.read().splitlines()
out = [f"{k}={v}" if ln.startswith(f"{k}=") else ln for ln in lines]
with open(path, "w", encoding="utf-8") as f:
    f.write("\n".join(out) + "\n")
PY
  else
    printf "%s=%s\n" "$key" "$val" >> "$PROPS"
  fi
}

manifest_rows() {
  grep -vE '^\s*(#|$)' "$MANIFEST"
}

manifest_stats() {
  python3 - "$MANIFEST" <<'PY'
import sys
from collections import Counter
total = 0
by_status = Counter()
by_cat = Counter()
with open(sys.argv[1], "r", encoding="utf-8") as f:
    for line in f:
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        parts = s.split("|")
        if len(parts) < 6:
            continue
        total += 1
        by_cat[parts[1]] += 1
        by_status[parts[5]] += 1
print(f"total={total} pure-dit-model={by_status['pure-dit-model']} pure-dit-driver={by_status['pure-dit-driver']} catalog-only={by_status['catalog-only']} categories={len(by_cat)}")
for k in sorted(by_cat):
    print(f"  - {k}: {by_cat[k]}")
PY
}

cmd="${1:-help}"
shift || true

case "$cmd" in
  getprop)
    ensure_props
    if [[ $# -eq 0 ]]; then
      while IFS='=' read -r k v; do
        [[ -z "$k" ]] && continue
        echo "[$k]: [$v]"
      done < "$PROPS"
    else
      get_prop "$1"
    fi
    ;;
  setprop)
    if [[ $# -lt 2 ]]; then
      echo "usage: ditos setprop <key> <value>" >&2
      exit 2
    fi
    set_prop "$1" "$2"
    echo "[ok] $1=$2"
    ;;
  pm)
    sub="${1:-list}"
    shift || true
    case "$sub" in
      list|modules)
        # shellcheck disable=SC1091
        source "$ROOT/profiles/mobile.conf"
        echo "DitOS mobile built-in modules:"
        echo "$MODULES" | tr ',' '\n' | sed 's/^/  package:org.ditos./'
        ;;
      drivers)
        cat_filter="${1:-}"
        if [[ -n "$cat_filter" ]]; then
          manifest_rows | awk -F'|' -v c="$cat_filter" '$2==c {printf "%3s | %-10s | %-26s | %-10s | %-10s | %s\n",$1,$2,$3,$4,$5,$6}'
        else
          manifest_rows | awk -F'|' '{printf "%3s | %-10s | %-26s | %-10s | %-10s | %s\n",$1,$2,$3,$4,$5,$6}'
        fi
        ;;
      categories)
        manifest_stats
        ;;
      info)
        echo "DitOS Package Manager (mobile profile)"
        manifest_stats
        ;;
      *)
        echo "usage: ditos pm [list|drivers [category]|categories|info]" >&2
        exit 2
        ;;
    esac
    ;;
  dumpsys)
    sub="${1:-all}"
    ensure_props
    echo "=== DitOS dumpsys: $sub ==="
    if [[ "$sub" == "all" || "$sub" == "mobile" ]]; then
      echo "OS:      $(get_prop ro.product.os) $(get_prop ro.build.version.release)"
      echo "Profile: $(get_prop ro.ditos.profile) (abi=$(get_prop ro.product.cpu.abi))"
      echo "Display: $(get_prop persist.sys.wm.size) @ $(get_prop persist.sys.wm.density)dpi"
    fi
    if [[ "$sub" == "all" || "$sub" == "drivers" ]]; then
      echo "--- Driver Catalog ---"
      manifest_stats
    fi
    if [[ "$sub" == "all" || "$sub" == "power" || "$sub" == "svc" ]]; then
      echo "--- Services ---"
      grep -E '^sys\.svc\.' "$PROPS" | sed 's/^/  /'
    fi
    if [[ "$sub" == "all" || "$sub" == "mem" ]]; then
      echo "--- Build Artifacts ---"
      ls -lh "$ROOT/build/profiles/"ditos_mobile_*.o 2>/dev/null || echo "  (mobile profile not built yet)"
    fi
    if [[ "$sub" == "all" || "$sub" == "storage" ]]; then
      echo "--- Storage Images ---"
      ls -lh "$ROOT/dist/ditos-disk.img" "$ROOT/build/disk.img" 2>/dev/null || echo "  (no disk image found; run ./ditos mkdisk)"
    fi
    ;;
  wm)
    sub="${1:-size}"
    shift || true
    case "$sub" in
      size)
        if [[ $# -ge 1 ]]; then
          set_prop persist.sys.wm.size "$1"
        fi
        echo "Physical size: $(get_prop persist.sys.wm.size)"
        ;;
      density)
        if [[ $# -ge 1 ]]; then
          set_prop persist.sys.wm.density "$1"
        fi
        echo "Physical density: $(get_prop persist.sys.wm.density)"
        ;;
      reset)
        set_prop persist.sys.wm.size "1080x2400"
        set_prop persist.sys.wm.density "420"
        echo "[ok] display reset to 1080x2400 @ 420dpi"
        ;;
      *)
        echo "usage: ditos wm [size [WxH]|density [dpi]|reset]" >&2
        exit 2
        ;;
    esac
    ;;
  svc)
    svc_name="${1:-}"
    action="${2:-status}"
    case "$svc_name" in
      wifi|bt|data|nfc|power)
        case "$action" in
          enable|on|1) set_prop "sys.svc.${svc_name}" "1"; echo "svc ${svc_name}: ENABLED" ;;
          disable|off|0) set_prop "sys.svc.${svc_name}" "0"; echo "svc ${svc_name}: DISABLED" ;;
          status)
            v="$(get_prop "sys.svc.${svc_name}")"
            [[ "$v" == "1" ]] && echo "svc ${svc_name}: ENABLED" || echo "svc ${svc_name}: DISABLED"
            ;;
          *) echo "usage: ditos svc <wifi|bt|data|nfc|power> [enable|disable|status]" >&2; exit 2 ;;
        esac
        ;;
      *)
        echo "usage: ditos svc <wifi|bt|data|nfc|power> [enable|disable|status]" >&2
        exit 2
        ;;
    esac
    ;;
  logcat)
    target="${1:-all}"
    found=0
    for f in "$ROOT/build/qemu_mvp.log" "$ROOT/build/qemu_reboot.log"; do
      if [[ -f "$f" ]]; then
        if [[ "$target" == "all" ]] || [[ "$f" == *"$target"* ]]; then
          echo "--- $f ---"
          cat "$f"
          found=1
        fi
      fi
    done
    if [[ $found -eq 0 ]]; then
      echo "(no QEMU logs in build/ yet; run ./ditos mvp-run or ./ditos adb shell status)"
    fi
    ;;
  am)
    sub="${1:-status}"
    case "$sub" in
      start)
        "$ROOT/ditos" sim
        ;;
      status)
        echo "ActivityManager: DitOS mobile UI bridge ready (pure-Dit shell/ui/agent_dispatch)"
        echo "Display: $(get_prop persist.sys.wm.size) @ $(get_prop persist.sys.wm.density)dpi"
        ;;
      *)
        echo "usage: ditos am [status|start]" >&2
        exit 2
        ;;
    esac
    ;;
  adb)
    sub="${1:-devices}"
    shift || true
    case "$sub" in
      devices)
        echo "List of devices attached"
        if [[ -f "$ROOT/build/ditos-mvp-rv32.elf" ]]; then
          echo "qemu-rv32-01	ready	model:DitOS_RV32_Virt"
        fi
        if [[ -f "$ROOT/build/ditos-mvp-arm64.elf" ]]; then
          echo "qemu-arm64-01	image	model:DitOS_ARM64_Virt"
        fi
        if [[ -f "$ROOT/build/ditos-mvp-x86_64.elf" ]]; then
          echo "qemu-x86_64-01	image	model:DitOS_x86_64_PC"
        fi
        ;;
      shell)
        if [[ ! -f "$ROOT/build/ditos-mvp-rv32.elf" ]]; then
          echo "error: build/ditos-mvp-rv32.elf not found (run ./ditos mvp-build first)" >&2
          exit 1
        fi
        cmd_str="${*:-status}"
        disk_tmp="$ROOT/build/adb-shell-disk.img"
        if [[ -f "$ROOT/dist/ditos-disk.img" ]]; then
          cp "$ROOT/dist/ditos-disk.img" "$disk_tmp"
        else
          "$ROOT/tools/ditos_mkdisk.sh" "$disk_tmp" 64 >/dev/null
        fi
        printf "%s\nhalt\n" "$cmd_str" \
          | timeout 10 qemu-system-riscv32 -machine virt -nographic -bios none \
            -global virtio-mmio.force-legacy=false \
            -kernel "$ROOT/build/ditos-mvp-rv32.elf" \
            -drive file="$disk_tmp",format=raw,if=none,id=hd0 -device virtio-blk-device,drive=hd0 \
            -netdev user,id=net0 -device virtio-net-device,netdev=net0
        ;;
      status)
        echo "adb bridge: ready (QEMU virtio-blk/virtio-net runner)"
        ;;
      *)
        echo "usage: ditos adb [devices|shell <cmd>|status]" >&2
        exit 2
        ;;
    esac
    ;;
  fastboot)
    sub="${1:-devices}"
    shift || true
    case "$sub" in
      devices)
        for img in "$ROOT/build/ditos-mvp-rv32.elf" "$ROOT/build/ditos-mvp-arm64.elf" "$ROOT/build/ditos-mvp-x86_64.elf" "$ROOT/dist/ditos-disk.img"; do
          [[ -f "$img" ]] && echo "$(basename "$img")	fastboot-ready	$(wc -c < "$img" | tr -d ' ')B"
        done
        ;;
      verify)
        if [[ -f "$ROOT/dist/SHA256SUMS" ]]; then
          (cd "$ROOT/dist" && sha256sum -c SHA256SUMS)
        else
          echo "error: dist/SHA256SUMS not found (run ./ditos release)" >&2
          exit 1
        fi
        ;;
      flash-disk)
        dest="${1:-$ROOT/build/flashed-disk.img}"
        "$ROOT/tools/ditos_mkdisk.sh" "$dest" 64
        ;;
      *)
        echo "usage: ditos fastboot [devices|verify|flash-disk [path]]" >&2
        exit 2
        ;;
    esac
    ;;
  bugreport)
    out="$ROOT/build/bugreport-$(date -u +%Y%m%dT%H%M%SZ).txt"
    {
      echo "DitOS Mobile Bugreport ($(date -u +%Y-%m-%dT%H:%M:%SZ))"
      echo "=========================================="
      "$0" dumpsys all
      echo ""
      echo "=== Properties ==="
      "$0" getprop
      echo ""
      echo "=== Toolchain (doctor) ==="
      "$ROOT/tools/ditos_doctor.sh" || true
    } > "$out"
    echo "[ok] bugreport written to $out"
    ;;
  help|*)
    cat <<'EOF'
DitOS Mobile Control Suite (Android-style CLI):
  adb [devices|shell <cmd>|status]            QEMU/device bridge & shell command runner
  logcat [mvp|reboot|all]                     Inspect real QEMU/build logs
  dumpsys [all|mobile|drivers|mem|storage|power]  Dump live mobile subsystem info
  getprop [key]                               Read mobile system properties
  setprop <key> <value>                       Update mobile system property
  pm [list|drivers [cat]|categories|info]     Query modules & 120-entry driver catalog
  am [status|start]                           Inspect/launch mobile simulation
  wm [size [WxH]|density [dpi]|reset]         Configure mobile display properties
  svc <wifi|bt|data|nfc|power> [enable|disable|status]  Toggle mobile subsystems
  fastboot [devices|verify|flash-disk [path]] Inspect/verify ELFs & DITB disk image
  bugreport                                   Generate timestamped diagnostic report
EOF
    ;;
esac
