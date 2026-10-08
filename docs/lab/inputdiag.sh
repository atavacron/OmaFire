#!/bin/bash
# inputdiag.sh — where do sunstone_mt_fix events stop? (uid 1000 session)
export XDG_RUNTIME_DIR=/run/user/1000
export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t $XDG_RUNTIME_DIR/hypr | head -1)
L=$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/hyprland.log
echo "== module"; cat /sys/module/sunstone_mt_fix/parameters/mode 2>&1; dmesg | grep sunstone_mt_fix | tail -4
echo "== evdev nodes"; grep -E 'N: Name|H: Handlers' /proc/bus/input/devices | paste - - | grep -iE 'sunstone|touch|pen'
echo "== hyprctl devices"; timeout 5 hyprctl devices | sed -n '/Tablet/,/^$/p;/tablet/,+3p' | head -30
echo "== seat access"; for n in /dev/input/event*; do printf '%s %s\n' "$n" "$(stat -c '%U:%G %a' $n)"; done
id alarm
echo "== hyprland.log input lines"; grep -inE 'tablet|libinput|input device|new device|seat' $L | tail -25 | cut -c1-160
echo "== cursor pos"; timeout 5 hyprctl cursorpos
