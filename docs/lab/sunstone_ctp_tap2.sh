#!/bin/sh
# sunstone_ctp_tap2.sh - tap test through the HID FEATURE-REPORT channel (not raw I2C).
#
# Why this run exists: a read of register 0x60 returned HID descriptor bytes ([05 0d 75 08 95 01]),
# showing address 0x01 *is* the HID interface, so the vendor's two-byte commands are feature reports
# (byte 0 = report id, byte 1 = data) rather than raw register writes. sunstone_ctp_cmd.ko now has a
# `feat` channel that sends them with hid_hw_raw_request(); both were accepted:
#
#     SET_FEATURE id 0x00 [00 69] -> 2 byte(s)     # the "reset" command
#     SET_FEATURE id 0x50 [50 01] -> 2 byte(s)     # change mode
#
# Both signals are logged, so the outcome is unambiguous:
#   * mt-eint rising while tapping -> the CONTROLLER senses; any remaining fault is in the report path
#   * mt-eint flat while tapping   -> the controller still is not sensing, and the next probe is the
#                                     vendor's remaining init (fw-reset-state / touch-ready flow)
#
# Safe: no module is loaded, unloaded, rebuilt or rebound; only feature reports are sent.
set -u

FEAT=/sys/module/sunstone_ctp_cmd/parameters/feat
LOG=/tmp/tap4.log
STEP=15
WINDOWS=12          # 12 x 15 s = 3 minutes

irq() { awk '/mt-eint/{s+=$2+$3+$4+$5+$6+$7+$8+$9} END{print s}' /proc/interrupts; }
evbytes() { grep -cE '^[0-9a-f]{8} ' "$LOG" 2>/dev/null || echo 0; }

: > "$LOG"
{
	echo "=== feature-channel tap test $(date -Is) ==="
	echo "baseline mt-eint=$(irq) inputs=$(ls /dev/input/event* 2>/dev/null | wc -l)"
	echo "feature channel: $([ -w "$FEAT" ] && echo writable || echo MISSING)"
} >> "$LOG"

EVS=$(ls /dev/input/event* 2>/dev/null)
if [ -n "$EVS" ]; then
	# shellcheck disable=SC2086  # word splitting intended: one hexdump over several event nodes
	( timeout $((WINDOWS * STEP + 45)) hexdump -C $EVS >> "$LOG" 2>&1 ) &
else
	echo "!! no input event nodes - IRQ signal only" >> "$LOG"
fi
sleep 1

echo "--- feature reset {00 69} ---" >> "$LOG"
echo "00 69" > "$FEAT" 2>>"$LOG"
sleep 1

echo "--- feature mode {50 01} ---" >> "$LOG"
echo "50 01" > "$FEAT" 2>>"$LOG"

i=0
while [ "$i" -lt "$WINDOWS" ]; do
	i=$((i + 1))
	echo "t=$((i * STEP))s mt-eint=$(irq) events=$(evbytes)" >> "$LOG"
	sleep "$STEP"
done

echo "=== TAP2_DONE $(date -Is) mt-eint=$(irq) events=$(evbytes) ===" >> "$LOG"
