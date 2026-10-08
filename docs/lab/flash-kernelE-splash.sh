#!/bin/bash
# flash-kernelE-splash.sh — splash experiment (checkpoint §5): flash kernel E
# (D + sunstone-splash) to p20, boot it, then watch for the ACM gadget.
# Writes ONLY p20 (boot). p21/p24/p25/p26 untouched.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
FB="$ROOT/tools/platform-tools/fastboot"
IMG="$ROOT/linux/boot-pilot-p24.img"
LOG="$ROOT/docs/lab/flash-kernelE-splash-$(date +%Y%m%d-%H%M%S).log"
WAIT_SECS="${WAIT_SECS:-900}"

log() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }

[[ -f $IMG ]] || { echo "missing $IMG" >&2; exit 1; }

log "=== flash-kernelE-splash start ==="
log "image: $(stat -c %s "$IMG") bytes  sha256=$(sha256sum "$IMG" | cut -c1-16)"

# 1. Wait for fastboot (manual Vol-Down+Power -> Recovery -> reboot to bootloader)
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

# 2. Flash kernel E to p20 (boot)
log "==> flashing kernel E (splash) to boot partition"
"$FB" flash boot "$IMG" 2>&1 | tee -a "$LOG"
rc=${PIPESTATUS[0]}
log "flash rc=$rc"

if (( rc != 0 )); then
  log "FLASH FAILED — not rebooting. Device is still in fastboot; decide manually."
  exit 1
fi

# 3. Boot it
log "==> fastboot reboot (booting kernel E — WATCH THE PANEL for magenta LINUX/KMSG)"
"$FB" reboot 2>&1 | tee -a "$LOG" || true

# 4. Watch for the ACM gadget (0525:a4a7) — kernel A's signature.
#    NOTE: the preloader (0e8d:2000) ALSO creates ttyACM0 via cdc_acm — matching any
#    ttyACM0 or 0e8d is a FALSE POSITIVE (bit us on 2026-09-10). Match the gadget VID:PID.
for i in $(seq 1 180); do
  if lsusb | grep -q "0525:a4a7"; then
    log "ACM GADGET UP at t=${i}s — kernel E BOOTS"
    lsusb | grep -iE '0525|0e8d' | tee -a "$LOG" || true
    log "DONE rc=0"
    exit 0
  fi
  if (( i % 15 == 0 )); then
    log "t=${i}s no gadget yet (usb: $(lsusb | grep -iE '1949|0e8d|0525' | tr '\n' ' '))"
  fi
  sleep 1
done
log "NO ACM in 180s — USB-dark like B/C/D (screen result decides; restore with docs/lab/restore-fireos.sh)"
log "DONE rc=2"
exit 2
