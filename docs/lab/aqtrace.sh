#!/bin/bash
# aqtrace.sh [seconds] [gdb script] - attach gdb to Hyprland, log the dprintf lines of the
# script (default: aquamarine frame scheduling and atomic ioctls), kick one frame with a
# cursor move, detach after N seconds.
secs=${1:-20}
script=${2:-/root/lab/aqtrace.gdb}
out=/tmp/aqtrace.log
P=$(pgrep -x Hyprland | head -1)
export XDG_RUNTIME_DIR=/run/user/0 HYPRLAND_INSTANCE_SIGNATURE=$(ls -t /run/user/0/hypr | head -1)
( sleep 4; hyprctl eval "hl.dispatch(hl.dsp.cursor.move({x=900,y=500}))" >/dev/null ) &
timeout -s INT "$secs" gdb -q -p "$P" -batch -x "$script" >"$out" 2>&1
sleep 1
grep -q '^State:.*[Tt]' /proc/"$P"/status && { echo "Hyprland left stopped, sending CONT"; kill -CONT "$P"; }
grep -E '^(Dprintf|No symbol|Function .* not defined)' "$out" | cut -c1-120
pat='^(schedule|output|pf |ioctl|drmHandle|damage|mon\.|aq\.)'
grep -E "$pat" "$out" | uniq -c | tail -40
echo "total lines: $(grep -cE "$pat" "$out")"
