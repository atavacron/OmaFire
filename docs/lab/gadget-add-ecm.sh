#!/bin/sh
# Switch the live UDC from builtin g_serial to configfs g1 = ACM + ECM.
# Console WILL drop at the unbind. Recover: power-cycle (boot gadget is g_serial).
# No firmware. No flash. Not TWRP f4.
set -u
G=/sys/kernel/config/usb_gadget/g1
UDC=112b1000.usb
LOG=/tmp/gadget-ecm.log
{
	echo "START $(date -Is)"
	mkdir -p "$G/functions/ecm.usb0"
	echo 02:00:00:00:00:02 > "$G/functions/ecm.usb0/dev_addr"
	echo 02:00:00:00:00:01 > "$G/functions/ecm.usb0/host_addr"
	if [ ! -e "$G/configs/c.1/ecm.usb0" ]; then
		ln -s "$G/functions/ecm.usb0" "$G/configs/c.1/"
	fi
	echo 0xEF > "$G/bDeviceClass"
	echo 0x02 > "$G/bDeviceSubClass"
	echo 0x01 > "$G/bDeviceProtocol"
	echo 0x0105 > "$G/idProduct"
	echo 120 > "$G/configs/c.1/MaxPower"
	echo "cfg: $(ls "$G/configs/c.1")"
	echo gadget.0 > /sys/bus/gadget/drivers/g_serial/unbind
	echo "unbound g_serial rc=$?"
	sleep 1
	echo "$UDC" > "$G/UDC"
	echo "bound g1 UDC=$(cat "$G/UDC") rc=$?"
	sleep 2
	for i in /sys/class/net/*; do
		n=$(basename "$i")
		[ "$n" = lo ] && continue
		echo "NET=$n"
		ip link set "$n" up || true
		ip addr add <lan-ip>/24 dev "$n" 2>/dev/null || true
	done
	ip -br l
	echo DONE
} >"$LOG" 2>&1
