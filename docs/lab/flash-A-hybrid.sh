#!/bin/bash
# flash-A-hybrid.sh — flash an A-derived boot image to p20 and boot it, then verify the
# p26/p24 HANDOFF on the console.
#
# IMG overrides which image is flashed (default linux/boot-A-hybrid.img), e.g.
#   IMG=linux/boot-A-dsiphy.img bash docs/lab/flash-A-hybrid.sh
# PART overrides the target partition (default "boot" = p20). Use it for device-tree
# flashes, which live in vendor_boot (p22) or dtbo (p10):
#   PART=vendor_boot IMG=docs/lab/dtb/work/p22-gpu-fixed.img bash docs/lab/flash-A-hybrid.sh
# Everything else — kernel A's cmdline, the initramfs, and the handoff — is unchanged,
# so any A-derived image boots identically apart from the deliberate patch.
#
# Writes ONLY the named partition (default p20 boot). p3/p4 (TEE), p5 (metadata), p10,
# p21, p24, p25 and p26 are never touched.
#
# Detection is gadget-VID:PID based, never ttyACM0: the MediaTek preloader
# (0e8d:2000) ALSO registers ttyACM0 via cdc_acm and produced a false pass on
# 2026-09-10. Kernel A's gadget is 0525:a4a7.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
FB="$ROOT/tools/platform-tools/fastboot"
IMG="${IMG:-$ROOT/linux/boot-A-hybrid.img}"
PART="${PART:-boot}"
LOG="$ROOT/docs/lab/flash-A-hybrid-$(date +%Y%m%d-%H%M%S).log"
WAIT_SECS="${WAIT_SECS:-900}"
GADGET="0525:a4a7"
DEV="/dev/ttyACM0"

log() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }

[[ -f $IMG ]] || { echo "missing $IMG" >&2; exit 1; }

log "=== flash-A-hybrid start ==="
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
  exit 1
fi

sleep 2
log "fastboot getvar product: $("$FB" getvar product 2>&1 | head -1)"

# 2. Flash to the target partition (p20 boot by default)
log "==> flashing $(basename "$IMG") to $PART partition"
"$FB" flash "$PART" "$IMG" 2>&1 | tee -a "$LOG"
rc=${PIPESTATUS[0]}
log "flash rc=$rc"
if (( rc != 0 )); then
  log "FLASH FAILED — not rebooting. Device still in fastboot; decide manually."
  exit 1
fi

# 3. Boot it
log "==> fastboot reboot (booting A-hybrid; init now waits up to 45s for eMMC p24)"
"$FB" reboot 2>&1 | tee -a "$LOG" || true

# 4. Wait for the gadget VID:PID
up=0
for i in $(seq 1 120); do
  if lsusb | grep -q "$GADGET"; then
    log "ACM GADGET UP at t=${i}s"
    up=1
    break
  fi
  sleep 1
done
if (( up == 0 )); then
  log "NO gadget in 120s — USB-dark. Restore with docs/lab/restore-fireos.sh"
  exit 2
fi

# 5. Read the console and look for the p24 handoff (the actual point of this flash).
#    The initramfs reports to /dev/ttyGS0 now, so the host can see the decision.
sleep 6
CAP="$ROOT/docs/lab/acm-handoff-$(date +%Y%m%d-%H%M%S).txt"
HO=0
for i in $(seq 1 20); do
  timeout 12 python3 "$ROOT/docs/lab/acm.py" read 8 >> "$CAP" 2>/dev/null || true
  if grep -qE "SUNSTONE-ROOTFS-ON-P24|sunstone: handing off|found rootfs on" "$CAP"; then
    HO=1
    log "HANDOFF SEEN on the USB console:"
    grep -m2 -E "found rootfs on|handing off|SUNSTONE-ROOTFS-ON-P24" "$CAP" | tee -a "$LOG"
    break
  fi
  sleep 4
done
if (( HO == 0 )); then
  log "HANDOFF NOT SEEN in 20 reads — capture at $CAP"
  tail -25 "$CAP" | tee -a "$LOG"
  log "DONE rc=3"
  exit 3
fi

# 6. Prove the interactive shell is actually inside the Arch rootfs (and that exactly
#    ONE shell owns the tty — two readers split every keystroke).
#    NOTE: the rootfs moved from the p24 pilot to p26 (Fire OS /data) when Omarchy was
#    installed there, so accept EITHER and report which one. Hard-coding p24 made this
#    check report a false failure (rc=4) on a handoff that had actually succeeded.
#    Grep ONLY the df reply, never the accumulated capture: the capture already contains
#    the step-5 banner ("found rootfs on /dev/mmcblk0p26"), so grepping it made this check
#    pass unconditionally — it never actually looked at df's output.
#    WAIT PROPERLY. The Arch rootfs's serial getty does not appear until ~2-3 minutes after
#    the handoff (systemd reaches serial-getty@ttyGS0 late in boot; measured 2026-09-11 —
#    the same boot answered 'df' fine at ~3 min). A short retry loop therefore reported rc=4
#    on several handoffs that had actually succeeded. Default 300s, overridable.
HANDSHAKE_WAIT="${HANDSHAKE_WAIT:-300}"
sleep 3
INROOT=""
i=0
while (( i * 20 < HANDSHAKE_WAIT )); do
  DFSHOT="$(timeout 20 python3 "$ROOT/docs/lab/acm.py" send 'df' 6 2>/dev/null || true)"
  printf '%s\n' "$DFSHOT" >> "$CAP"
  for p in mmcblk0p26 mmcblk0p24; do
    if printf '%s' "$DFSHOT" | grep -q "$p"; then INROOT="$p"; break 2; fi
  done
  i=$(( i + 1 ))
  log "  …still waiting for the rootfs console (~$(( i * 20 ))s of ${HANDSHAKE_WAIT}s)"
  sleep 20
done
if [[ -n $INROOT ]]; then
  log "CONFIRMED: console shell reports /dev/$INROOT as a mounted filesystem"
  printf '%s\n' "$DFSHOT" | grep -m2 -- "$INROOT" | tee -a "$LOG"
  log "DONE rc=0 — handoff to /dev/$INROOT works end to end"
  exit 0
fi
log "handoff seen but the rootfs console never answered within ${HANDSHAKE_WAIT}s (no mmcblk0p26/p24 in df)"
log "capture: $CAP"
log "DONE rc=4"
exit 4
