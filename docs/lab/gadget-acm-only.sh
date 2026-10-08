#!/bin/sh
# Restore builtin g_serial. Console drops until g_serial rebinds.
set -u
G=/sys/kernel/config/usb_gadget/g1
LOG=/tmp/gadget-acm-only.log
{
	echo "START $(date -Is)"
	echo "" > "$G/UDC" 2>/dev/null || true
	sleep 1
	echo gadget.0 > /sys/bus/gadget/drivers/g_serial/bind
	echo "bind rc=$?"
	sleep 1
	cat /sys/class/udc/112b1000.usb/uevent
	echo DONE
} >"$LOG" 2>&1
