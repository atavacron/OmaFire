#!/bin/sh
# Runtime software-GL Hyprland probe. Requires vgem (renderD128) already loaded.
# Does not flash, does not touch Mali, does not reboot.
set -eu
export XDG_RUNTIME_DIR=/tmp/xdg
export LIBSEAT_BACKEND=seatd
export LIBGL_ALWAYS_SOFTWARE=1
export MESA_LOADER_DRIVER_OVERRIDE=swrast
export GALLIUM_DRIVER=llvmpipe
export AQ_DRM_DEVICES=/dev/dri/card0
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

pkill -x modetest 2>/dev/null || true
sleep 1

rm -f /tmp/hypr.out
nohup Hyprland --i-am-really-stupid >/tmp/hypr.out 2>&1 &
echo "HYPR_PID:$!"
sleep 5
echo "--- pgrep ---"
pgrep -a Hyprland || echo "no Hyprland"
echo "--- dri ---"
ls /dev/dri
echo "--- hypr.out ---"
tail -100 /tmp/hypr.out 2>/dev/null || true
echo "--- seatd ---"
tail -20 /tmp/seatd.log 2>/dev/null || true
echo "HYPR_TRY_DONE"
