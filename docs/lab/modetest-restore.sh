#!/bin/sh
# Restore the held modetest picture after a compositor probe.
set -eu
pkill -x Hyprland 2>/dev/null || true
sleep 1
dump=$(modetest -M mediatek 2>/dev/null)
CONN=$(printf '%s\n' "$dump" | awk '/connected/ && /DSI/ {print $1; exit}')
CRTC=$(printf '%s\n' "$dump" | awk '/^CRTCs:/{f=1; next} f && /^[0-9]/ {print $1; exit}')
PLANE=$(printf '%s\n' "$dump" | awk '/^Planes:/{f=1; next} f && /^[0-9]/ {print $1; exit}')
[ -n "$CONN" ] && [ -n "$CRTC" ] && [ -n "$PLANE" ] || { echo "FAIL: id discovery"; exit 1; }
FIFO=/run/sunstone-kiosk.fifo
[ -p "$FIFO" ] || { rm -f "$FIFO"; mkfifo "$FIFO"; }
sleep infinity >"$FIFO" &
modetest -M mediatek -s "$CONN:1200x2000" -P "$PLANE@$CRTC:1200x2000@AR24" <"$FIFO" >/tmp/mt.out 2>&1 &
echo "RESTORE pid=$! conn=$CONN crtc=$CRTC plane=$PLANE"
sleep 1
pgrep -a modetest || echo "FAIL: modetest not running"
echo "RESTORE_DONE"
