#!/bin/sh
set -eu
export XDG_RUNTIME_DIR=/tmp/xdg
export LIBSEAT_BACKEND=seatd
export WLR_RENDERER=pixman
export WLR_BACKENDS=drm,libinput
export WLR_NO_HARDWARE_CURSORS=1
# CTP often enumerates with no /dev/input; wlroots otherwise refuses to start.
export WLR_LIBINPUT_NO_DEVICES=1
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
pkill -x cage 2>/dev/null || true
pkill -x Hyprland 2>/dev/null || true
pkill -x modetest 2>/dev/null || true
sleep 1
rm -f /tmp/labwc.out
nohup labwc -s foot >/tmp/labwc.out 2>&1 &
echo "LABWC_PID:$!"
sleep 5
echo "--- pgrep ---"
pgrep -a labwc || echo "no labwc"
pgrep -a foot || echo "no foot"
echo "--- log ---"
tail -50 /tmp/labwc.out 2>/dev/null || true
echo "LABWC_TRY_DONE"
