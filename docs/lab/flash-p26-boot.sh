#!/bin/bash
# flash-p26-boot.sh — one fastboot session to arm the p26 install:
#   1. TWRP         -> p21 (recovery)   [documented safe path: recovery-only flash]
#   2. boot-A-hybrid-> p20 (boot)       [kernel A verbatim + p26-aware initramfs]
# then 'fastboot reboot recovery' so TWRP comes up for the adb transfer.
#
# WRITES ONLY p20 and p21. Never touches p3/p4 (tee1/tee2 — FBE keys), p5 (metadata),
# p25 (super) or p26. Stock recovery is in docs/lab/undo-kit/recovery.img (1a56490d…)
# if TWRP ever needs to come off again.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
FB="$ROOT/tools/platform-tools/fastboot"
TWRP="$ROOT/docs/lab/undo-kit/recovery-twrp.img"
BOOT="$ROOT/linux/boot-A-hybrid.img"
WAIT_SECS="${WAIT_SECS:-900}"
LOG="$ROOT/docs/lab/flash-p26-boot-$(date +%Y%m%d-%H%M%S).log"

log() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }

TWRP_SHA=bf83f32f13ef3cb496b0fa3d8fc2633beed59b626e002f94b82695f802786e5c
for f in "$TWRP" "$BOOT"; do
  [[ -f $f ]] || { echo "missing $f" >&2; exit 1; }
done
log "=== flash-p26-boot start ==="
log "twrp: $(stat -c %s "$TWRP") bytes  sha256=$(sha256sum "$TWRP" | cut -c1-16)"
log "boot: $(stat -c %s "$BOOT") bytes  sha256=$(sha256sum "$BOOT" | cut -c1-16)"
if [ "$(sha256sum "$TWRP" | cut -d' ' -f1)" != "$TWRP_SHA" ]; then
  log "FATAL: TWRP image sha does not match the undo-kit value — refusing to flash"
  exit 1
fi

# ---- wait for fastboot ----
found=0
for i in $(seq 1 "$WAIT_SECS"); do
  devs="$("$FB" devices 2>/dev/null | tr '\n' ' ')"
  if echo "$devs" | grep -q fastboot; then log "FASTBOOT at t=${i}s :: $devs"; found=1; break; fi
  (( i % 15 == 0 )) && log "t=${i}s waiting (usb: $(lsusb | grep -icE '1949|0e8d|0525|18d1') match)"
  sleep 1
done
(( found )) || { log "TIMEOUT: no fastboot after ${WAIT_SECS}s"; log "Boot Recovery, pick 'reboot to bootloader', rerun."; exit 1; }

sleep 2
log "getvar product: $("$FB" getvar product 2>&1 | head -1)"
log "current slots: $(lsusb | grep -iE '0525|0e8d|18d1|1949' | tr '\n' '|')"

# ---- 1. TWRP -> recovery (p21) ----
log "==> flashing TWRP to recovery"
"$FB" flash recovery "$TWRP" 2>&1 | tee -a "$LOG"; rc=$?
log "recovery flash rc=$rc"
(( rc == 0 )) || { log "FLASH FAILED — staying in fastboot, decide manually"; exit 2; }

# ---- 2. p26-aware kernel -> boot (p20) ----
log "==> flashing boot-A-hybrid (p26-aware initramfs) to boot"
"$FB" flash boot "$BOOT" 2>&1 | tee -a "$LOG"; rc=$?
log "boot flash rc=$rc"
(( rc == 0 )) || { log "FLASH FAILED — staying in fastboot, decide manually"; exit 3; }

# ---- 3. boot into TWRP (p21 is TWRP now) ----
log "==> fastboot reboot recovery (TWRP)"
"$FB" reboot recovery 2>&1 | tee -a "$LOG" || true
log "DONE rc=0 — now run docs/lab/p26-install-rootfs.sh (it waits for TWRP adb)"
