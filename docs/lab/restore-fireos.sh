#!/bin/bash
# restore-fireos.sh — wait for LK fastboot, flash stock boot.img to p20, reboot to Fire OS.
# Recovery-only philosophy is LIFTED here: this is the deliberate, user-approved
# restore of the boot slot so Fire OS boots again. Nothing else is written.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
FB="$ROOT/tools/platform-tools/fastboot"
ADB="$ROOT/tools/platform-tools/adb"
BOOT="$ROOT/docs/lab/undo-kit/boot.img"
LOG="$ROOT/docs/lab/restore-fireos-$(date +%Y%m%d-%H%M%S).log"
WAIT_SECS="${WAIT_SECS:-900}"

log() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }

[[ -f $BOOT ]] || { echo "missing $BOOT" >&2; exit 1; }

log "=== restore-fireos start ==="
log "boot.img: $(stat -c %s "$BOOT") bytes  sha256=$(sha256sum "$BOOT" | cut -c1-16)"

# 1. Wait for fastboot
found=0
for i in $(seq 1 "$WAIT_SECS"); do
  devs="$("$FB" devices 2>/dev/null | tr '\n' ' ')"
  if echo "$devs" | grep -q fastboot; then
    log "FASTBOOT at t=${i}s :: $devs"
    found=1
    break
  fi
  if (( i % 15 == 0 )); then
    log "t=${i}s waiting (usb: $(lsusb | grep -icE '1949|0e8d|0525|18d1') match)"
  fi
  sleep 1
done

if (( found == 0 )); then
  log "TIMEOUT: no fastboot after ${WAIT_SECS}s"
  log "Boot to Recovery, pick 'reboot to bootloader', then rerun this script."
  exit 1
fi

sleep 2
log "fastboot getvar product: $("$FB" getvar product 2>&1 | head -1)"
$FB oem device-info 2>&1 | tee -a "$LOG" || true

# 2. Flash stock boot image to p20
log "==> flashing boot.img (32 MB) to boot partition"
"$FB" flash boot "$BOOT" 2>&1 | tee -a "$LOG"
rc=${PIPESTATUS[0]}
log "flash rc=$rc"

if (( rc != 0 )); then
  log "FLASH FAILED — not rebooting. Device is still in fastboot; decide manually."
  exit 1
fi

# 3. Reboot into Fire OS
log "==> fastboot reboot"
"$FB" reboot 2>&1 | tee -a "$LOG" || true

# 4. Watch for Fire OS adb
for i in $(seq 1 240); do
  st="$("$ADB" get-state 2>/dev/null || true)"
  if [ "$st" = "device" ]; then
    log "FIRE OS ADB UP at t=${i}s — restore successful"
    "$ADB" shell getprop ro.build.version.name 2>&1 | tee -a "$LOG" || true
    "$ADB" devices -l | tee -a "$LOG"
    log "DONE rc=0"
    exit 0
  fi
  if (( i % 20 == 0 )); then
    log "waiting for Fire OS t=${i}s st=${st:-none} usb=$(lsusb | grep -icE '1949|0e8d|0525')"
  fi
  sleep 1
done
log "boot img flashed OK but Fire OS adb did not appear in 240s"
log "DONE rc=2"
exit 2
