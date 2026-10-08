#!/bin/bash
# touchpath.sh [secs] — check each layer of the touch path while the operator touches.
S=${1:-12}
export XDG_RUNTIME_DIR=/run/user/1000
export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t $XDG_RUNTIME_DIR/hypr | head -1)
irq() { grep hid-over-i2c /proc/interrupts | awk '{s=0; for(i=2;i<=9;i++) s+=$i; print s}'; }
echo "== module: $(grep -o '^sunstone_mt_fix [0-9]* [0-9]*' /proc/modules || echo NOT LOADED) mode=$(cat /sys/module/sunstone_mt_fix/parameters/mode 2>/dev/null)"
systemctl is-active sunstone-mt-fix 2>/dev/null
grep -E 'N: Name|H: Handlers' /proc/bus/input/devices | paste - - | grep -iE 'sunstone|0603' | cut -c1-110
echo "== hyprland tablets"; timeout 5 hyprctl devices | sed -n '/^Tablets:/,/^[A-Z]/p' | grep -vE '^\s*$' | head -8
echo "== hyprland touch"; timeout 5 hyprctl devices | sed -n '/^Touch:/,/^[A-Z]/p' | head -4
p=$(grep -l sunstone-pen /sys/class/input/event*/device/name 2>/dev/null | head -1 | sed 's#/device/name##;s#.*/##')
a=$(irq); c0=$(dmesg | grep -c sunstone_mt_fix); cur0=$(timeout 5 hyprctl cursorpos)
echo "== touch the screen for ${S}s (pen node: ${p:-none})"
if [ -n "$p" ]; then timeout $S cat /dev/input/$p | wc -c > /tmp/pen-bytes & fi
sleep $S; wait
b=$(irq); c1=$(dmesg | grep -c sunstone_mt_fix)
echo "== ctp irqs: $((b-a))   mt_fix log lines: $((c1-c0))   pen evdev bytes: $(cat /tmp/pen-bytes 2>/dev/null)"
echo "== cursor $cur0 -> $(timeout 5 hyprctl cursorpos)"
dmesg | grep -E 'sunstone_mt_fix|i2c_hid|hid-multitouch' | tail -4
