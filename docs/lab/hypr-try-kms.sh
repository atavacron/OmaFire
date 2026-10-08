#!/bin/sh
# Software Hyprland on the mediatek KMS card. No vgem. No Mali.
set -eu
export XDG_RUNTIME_DIR=/tmp/xdg
export LIBSEAT_BACKEND=seatd
export LIBGL_ALWAYS_SOFTWARE=1
export MESA_LOADER_DRIVER_OVERRIDE=kms_swrast
export AQ_DRM_DEVICES=/dev/dri/card0
unset GALLIUM_DRIVER || true
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"

if ! pgrep -x seatd >/dev/null 2>&1; then
	seatd >/tmp/seatd.log 2>&1 &
	i=0
	while [ ! -S /run/seatd.sock ] && [ "$i" -lt 25 ]; do
		i=$((i + 1))
		sleep 0.2
	done
fi
[ -S /run/seatd.sock ] || { echo "FAIL: no /run/seatd.sock"; exit 1; }

pkill -x Hyprland 2>/dev/null || true
pkill -x modetest 2>/dev/null || true
sleep 1
rm -f /tmp/hypr.out
nohup Hyprland --i-am-really-stupid >/tmp/hypr.out 2>&1 &
echo "HYPR_PID:$!"
sleep 6
echo "--- pgrep ---"
pgrep -a Hyprland || echo "no Hyprland"
echo "--- dri ---"
ls /dev/dri
echo "--- log ---"
grep -E "renderer|CREATE_DUMB|Monitor|failed|EGL|kms_swrast|swrast" /tmp/hypr.out 2>/dev/null | tail -30
LOG=$(ls -d /tmp/xdg/hypr/*/hyprland.log 2>/dev/null | tail -1 || true)
[ -n "$LOG" ] && grep -E "renderer|CREATE_DUMB|no matching|Failed to initialize|Monitor" "$LOG" | tail -20
echo "HYPR_KMS_DONE"
