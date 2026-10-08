#!/bin/sh
# sunstone_ctp_tap3.sh - mode sweep through the CORRECT feature report (0x02), with tap windows.
#
# Corrected understanding (from the device's own report descriptor):
#   Feature report IDs present: 0x02, 0x03, 0x0A.  0x50 and 0x60 do NOT exist.
# So the vendor's two-byte commands are PAYLOAD bytes inside a real report, not report ids:
#     {0x50, <mode>}  = change-mode,  {0x00, 0x69} = bootloader reset
# and the channel is report 0x02:
#     echo "02 00 69" > .../parameters/feat     # reset
#     echo "02 50 01" > .../parameters/feat     # change mode -> 0x01
# (corroboration: hid-multitouch logged "failed to fetch feature 3" and "feature 10" = 0x0A, and the
#  DT's novatek,wakeup-id is 0x0A; a GET on 0x02 returns {02, 0a}.)
#
# The earlier sweeps sent these payloads as report ids, i.e. into nothing - which is why they did
# nothing. This run sweeps the mode values through report 0x02, one tap window each.
#
# Safe: no module load/unload/rebuild, no rebinding; feature reports only.
set -u

FEAT=/sys/module/sunstone_ctp_cmd/parameters/feat
LOG=/tmp/tap5.log
WINDOW=45
MODES="01 00 02 03"

irq() { awk '/mt-eint/{s+=$2+$3+$4+$5+$6+$7+$8+$9} END{print s}' /proc/interrupts; }
evbytes() { grep -cE '^[0-9a-f]{8} ' "$LOG" 2>/dev/null || echo 0; }

: > "$LOG"
{
	echo "=== corrected-channel sweep $(date -Is) ==="
	echo "baseline mt-eint=$(irq) inputs=$(ls /dev/input/event* 2>/dev/null | wc -l)"
	echo "feature channel: $([ -w "$FEAT" ] && echo writable || echo MISSING)"
} >> "$LOG"

EVS=$(ls /dev/input/event* 2>/dev/null)
if [ -n "$EVS" ]; then
	# shellcheck disable=SC2086  # word splitting intended
	( timeout $(( ${#MODES} * WINDOW + 90 )) hexdump -C $EVS >> "$LOG" 2>&1 ) &
else
	echo "!! no input event nodes - IRQ signal only" >> "$LOG"
fi
sleep 1

echo "--- reset {00 69} into report 02 ---" >> "$LOG"
echo "02 00 69" > "$FEAT" 2>>"$LOG"
sleep 1

for m in $MODES; do
	echo "=== MODE=$m mt-eint=$(irq) events=$(evbytes) ===" >> "$LOG"
	echo "02 50 $m" > "$FEAT" 2>>"$LOG"
	sleep "$WINDOW"
done

echo "=== SWEEP3_DONE $(date -Is) mt-eint=$(irq) events=$(evbytes) ===" >> "$LOG"
