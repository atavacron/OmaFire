#!/bin/sh
set -eu
export XDG_RUNTIME_DIR=/tmp/xdg
export LIBSEAT_BACKEND=seatd
export WLR_RENDERER=pixman
export WLR_BACKENDS=drm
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
pkill -x Hyprland 2>/dev/null || true
pkill -x modetest 2>/dev/null || true
sleep 1
rm -f /tmp/cage.out
nohup cage -- foot >/tmp/cage.out 2>&1 &
echo "CAGE_PID:$!"
sleep 4
echo "--- pgrep ---"
pgrep -a cage || echo "no cage"
pgrep -a foot || echo "no foot"
echo "--- log ---"
tail -40 /tmp/cage.out 2>/dev/null || true
echo "CAGE_TRY_DONE"
