#!/bin/sh
# Compare CMA around a short labwc run vs cage. Restores cage.
set -u
export XDG_RUNTIME_DIR=/tmp/xdg
export LIBSEAT_BACKEND=seatd
export WLR_RENDERER=pixman
export WLR_BACKENDS=drm
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"

echo "=== BEFORE (cage up) ==="
grep -i cma /proc/meminfo
pgrep -a cage || true

pkill -x cage 2>/dev/null || true
pkill -x foot 2>/dev/null || true
pkill -x labwc 2>/dev/null || true
sleep 1
echo "=== AFTER CAGE DOWN ==="
grep -i cma /proc/meminfo

rm -f /tmp/labwc-probe.out
nohup labwc -s true >/tmp/labwc-probe.out 2>&1 &
LPID=$!
echo "LABWC_PID=$LPID"
sleep 2
echo "=== DURING LABWC ==="
grep -i cma /proc/meminfo
pgrep -a labwc || echo "labwc dead"
echo "=== labwc log ==="
grep -E "dumb|swapchain|ENOMEM|Cannot allocate|Modesetting|pixman|DSI" /tmp/labwc-probe.out | tail -30
echo "=== dmesg delta keywords ==="
dmesg | grep -iE "cma_alloc|cma: |drm.*fail|mediatek.*fail" | tail -10

pkill -x labwc 2>/dev/null || true
sleep 1
echo "=== AFTER LABWC KILL ==="
grep -i cma /proc/meminfo

# restore the working compositor
nohup cage -- foot >/tmp/cage.out 2>&1 &
sleep 3
echo "=== RESTORED ==="
pgrep -a cage || echo "FAIL no cage"
pgrep -a foot || echo "FAIL no foot"
grep -E "Modesetting|pixman" /tmp/cage.out | tail -5
echo "PROBE_DONE"
