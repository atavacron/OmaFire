#!/bin/bash
# ctpraw.sh [secs] — capture raw CTP HID reports (hidraw) and per-evdev byte counts while touched.
S=${1:-10}
h=$(ls -d /sys/bus/hid/devices/0018:0603:6E0C.*/hidraw/hidraw* 2>/dev/null | head -1 | xargs -r basename)
echo "== hidraw: ${h:-none}"
irq() { grep hid-over-i2c /proc/interrupts | awk '{print $2}'; }
a=$(irq)
[ -n "$h" ] && timeout $S cat /dev/$h > /tmp/ctp.raw &
for e in /sys/class/input/event*; do
	n=$(cat $e/device/name)
	case "$n" in *0603*|sunstone-pen) timeout $S cat /dev/input/$(basename $e) | wc -c > /tmp/ev-$(basename $e).cnt & ;; esac
done
sleep $S; wait
echo "== ctp irqs: $(( $(irq) - a ))   hidraw bytes: $(stat -c %s /tmp/ctp.raw 2>/dev/null)"
for f in /tmp/ev-event*.cnt; do e=$(basename $f .cnt | cut -d- -f2); echo "  $e $(cat /sys/class/input/$e/device/name): $(cat $f) bytes"; done
echo "== report ids (first byte after the 2-byte length) and sizes"
od -An -tx1 -v -w79 /tmp/ctp.raw 2>/dev/null | awk '{print $1, NF}' | sort | uniq -c | head
od -An -tx1 -v -w79 /tmp/ctp.raw 2>/dev/null | head -3 | cut -c1-100
