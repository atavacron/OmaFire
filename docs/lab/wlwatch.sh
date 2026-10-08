#!/bin/bash
# wlwatch.sh <log> [seconds] - per-second commit / frame-done / vblank-IRQ counts for a
# WAYLAND_DEBUG=1 client log written by wlclock.sh; on the first idle second, print the
# protocol lines around the stall.
log=${1:-/tmp/wlclock-0.log}
secs=${2:-30}
c() { grep -c 'wl_surface#[0-9]*\.commit' "$log"; }
d() { grep -c 'wl_callback#[0-9]*\.done' "$log"; }
o() { awk '/disp_ovl/{print $2}' /proc/interrupts; }
for i in $(seq "$secs"); do
	a=$(c) b=$(d) v=$(o)
	sleep 1
	dc=$(( $(c)-a )) dd=$(( $(d)-b )) dv=$(( $(o)-v ))
	echo "t=$i commits+$dc frame_done+$dd vblank_irq+$dv"
	if [ "$dc" -eq 0 ]; then
		echo "--- stalled; last protocol lines:"
		tail -12 "$log" | cut -c1-150
		exit 0
	fi
done
