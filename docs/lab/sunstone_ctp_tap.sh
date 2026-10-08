#!/bin/sh
# sunstone_ctp_tap.sh - tap test on a freshly enumerated touch, after a hardware reset + mode-set.
#
# State this expects (established 2026-09-18): the HID transport was reloaded, so the controller is
# enumerated with /dev/input/event* present, and the hardware reset left its IRQ line live again
# (mt-eint had been frozen at 10981 for the whole session; after the reset it started ticking).
#
# Two independent signals, because they answer different questions:
#   * mt-eint time series -> is the CONTROLLER sensing/asserting at all? (does not need /dev nodes)
#   * /dev/input bytes    -> is a report reaching USERSPACE? (what the desktop needs)
#
# A rising IRQ count with zero input bytes means the chip senses but the HID/report path is wrong;
# a flat IRQ count means the chip is not sensing and no amount of userspace work will help.
set -u

PARAM=/sys/module/sunstone_ctp_cmd/parameters/send
LOG=/tmp/tap3.log
WINDOWS=9          # 9 x 20 s = 3 minutes of tapping
STEP=20

irq() { awk '/mt-eint/{s+=$2+$3+$4+$5+$6+$7+$8+$9} END{print s}' /proc/interrupts; }
evbytes() { grep -cE '^[0-9a-f]{8} ' "$LOG" 2>/dev/null || echo 0; }

: > "$LOG"
{
	echo "=== tap test $(date -Is) ==="
	echo "baseline mt-eint=$(irq) inputs=$(ls /dev/input/event* 2>/dev/null | wc -l)"
	echo "channel: $([ -w "$PARAM" ] && echo writable || echo MISSING)"
} >> "$LOG"

EVS=$(ls /dev/input/event* 2>/dev/null)
if [ -n "$EVS" ]; then
	# shellcheck disable=SC2086  # word splitting intended: one hexdump over several event nodes
	( timeout $((WINDOWS * STEP + 60)) hexdump -C $EVS >> "$LOG" 2>&1 ) &
else
	echo "!! no input event nodes - only the IRQ signal will be available" >> "$LOG"
fi
sleep 1

echo "--- vendor reset {00 69} ---" >> "$LOG"
echo "00 69" > "$PARAM" 2>>"$LOG"
sleep 1

echo "--- change mode {50 01} ---" >> "$LOG"
echo "50 01" > "$PARAM" 2>>"$LOG"

i=0
while [ "$i" -lt "$WINDOWS" ]; do
	i=$((i + 1))
	echo "t=$((i * STEP))s mt-eint=$(irq) events=$(evbytes)" >> "$LOG"
	sleep "$STEP"
done

echo "=== TAP_DONE $(date -Is) mt-eint=$(irq) events=$(evbytes) ===" >> "$LOG"
