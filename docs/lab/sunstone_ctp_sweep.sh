#!/bin/sh
# sunstone_ctp_sweep.sh - reset the Novatek CTP, sweep change-mode values, capture the results.
#
# Commands come from the vendor driver (docs/CHECKPOINT-20260917-picture-probe.md §11):
#     reset       = I2C write {0x00, 0x69}
#     change mode = I2C write {0x50, <mode>}
#
# They go through sunstone_ctp_cmd.ko because userspace i2c-dev writes to 0x01 return EBUSY (i2c-hid
# owns the address). Payloads are HEX: "50 01", not "50 1".
#
# Logs two independent signals per mode, so "the chip is silent" can be told apart from "the chip
# reports but the HID layer drops it":
#     * /dev/input/event* bytes  (what reaches userspace)
#     * mt-eint interrupt count  (whether the controller is asserting at all)
#
# Safe: touches no modules other than the command channel, loads/unloads/rebinds nothing, so it cannot
# repeat the 2026-09-18 boot wedge.
set -u

PARAM=/sys/module/sunstone_ctp_cmd/parameters/send
LOG=/tmp/tap.log
WINDOW=70
MODES="01 00 02 03"

: > "$LOG"
echo "=== sweep start $(date -Is) ===" >> "$LOG"
echo "command channel: $([ -w "$PARAM" ] && echo writable || echo MISSING)" >> "$LOG"

( timeout $((WINDOW * 4 + 60)) hexdump -C /dev/input/event0 /dev/input/event1 /dev/input/event2 \
	>> "$LOG" 2>&1 ) &
sleep 1

echo "--- reset {00 69} ---" >> "$LOG"
echo "00 69" > "$PARAM" 2>>"$LOG"
sleep 2

for m in $MODES; do
	echo "=== MODE=$m uptime=$(cut -d. -f1 /proc/uptime) mt-eint=$(awk '/mt-eint/{s+=$2+$3+$4+$5+$6+$7+$8+$9} END{print s}' /proc/interrupts) ===" >> "$LOG"
	echo "50 $m" > "$PARAM" 2>>"$LOG"
	sleep "$WINDOW"
done

echo "=== SWEEP_DONE $(date -Is) ===" >> "$LOG"
{
	echo "--- after: mt-eint ---"
	grep -i mt-eint /proc/interrupts
	echo "--- driver still bound ---"
	ls -l /sys/bus/i2c/devices/0-0001/driver 2>&1 | sed 's/.*-> //'
} >> "$LOG"
