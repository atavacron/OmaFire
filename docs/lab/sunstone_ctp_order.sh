#!/bin/sh
# sunstone_ctp_order.sh - the OTHER ordering: hardware reset first, vendor mode-set LAST, display up.
#
# Why: the first sweep issued {00 69} + {50 <mode>} over I2C only, and the controller asserted nothing
# at all (mt-eint frozen at 10981 through all four modes and a full tap window). The chip does ACK I2C
# writes, so it is powered and responsive - it is simply not reporting.
#
# In the vendor stack the reset is a HARDWARE pulse on the CTP reset pin (pin 5, shared with the panel
# module via nt36523b_share_tp_resetpin_control), and the mode-set comes after it. mainline's i2c-hid
# pulses that same pin on every bind. So this run:
#
#     1. unbinds i2c-hid   (releases the client)
#     2. rebinds it        -> mainline performs the pin reset
#     3. sends {00 69}     -> vendor bootloader reset
#     4. sends {50 <m>} last, one window per mode
#
# i.e. the mode-set is the final thing the controller sees before it is expected to report.
#
# Safe: no module is loaded, unloaded or rebuilt; only the i2c-hid client is unbound/rebound, which is
# the documented recovery step for a stale touch session and cannot wedge the display.
set -u

PARAM=/sys/module/sunstone_ctp_cmd/parameters/send
LOG=/tmp/tap2.log
WINDOW=60

: > "$LOG"
echo "=== order test start $(date -Is) ===" >> "$LOG"

echo "--- unbind i2c-hid ---" >> "$LOG"
echo 0-0001 > /sys/bus/i2c/drivers/i2c_hid_of/unbind 2>>"$LOG"
sleep 2

echo "--- rebind i2c-hid (mainline pulses the shared reset pin here) ---" >> "$LOG"
echo 0-0001 > /sys/bus/i2c/drivers/i2c_hid_of/bind 2>>"$LOG"
sleep 3

echo "--- vendor reset {00 69} ---" >> "$LOG"
echo "00 69" > "$PARAM" 2>>"$LOG"
sleep 1

# Capture starts AFTER the rebind: unbinding i2c-hid removes the input nodes, so a capture opened
# before it dies with "No such device" and the whole tap window is wasted (observed on the first try).
# Enumerate whatever event nodes exist now, rather than assuming 0/1/2.
EVS=$(ls /dev/input/event* 2>/dev/null)
echo "--- capturing: ${EVS:-NONE} ---" >> "$LOG"
if [ -n "$EVS" ]; then
	# shellcheck disable=SC2086  # word splitting is intended: one hexdump, several files
	( timeout $((WINDOW * 3 + 60)) hexdump -C $EVS >> "$LOG" 2>&1 ) &
else
	echo "!! no input event nodes after rebind" >> "$LOG"
fi

for m in 01 00 02; do
	echo "=== MODE=$m uptime=$(cut -d. -f1 /proc/uptime) mt-eint=$(awk '/mt-eint/{s+=$2+$3+$4+$5+$6+$7+$8+$9} END{print s}' /proc/interrupts) ===" >> "$LOG"
	echo "50 $m" > "$PARAM" 2>>"$LOG"
	sleep "$WINDOW"
done

echo "=== ORDER_DONE $(date -Is) ===" >> "$LOG"
{
	echo "--- mt-eint after ---"
	grep -i mt-eint /proc/interrupts
	echo "--- bound driver ---"
	ls -l /sys/bus/i2c/devices/0-0001/driver 2>&1 | sed 's/.*-> //'
} >> "$LOG"
