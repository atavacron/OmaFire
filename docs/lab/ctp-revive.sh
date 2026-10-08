#!/bin/bash
# ctp-revive.sh — re-initialise the NT36523N CTP after a panel reload reset it under a bound
# i2c-hid: drop sunstone_mt_fix, rebind i2c_hid_of 0-0001, reload sunstone_mt_fix mode=4.
MOD=/lib/modules/$(uname -r)/extra/sunstone_mt_fix.ko
grep -q '^sunstone_mt_fix ' /proc/modules && rmmod sunstone_mt_fix && echo "rmmod sunstone_mt_fix ok"
echo 0-0001 > /sys/bus/i2c/drivers/i2c_hid_of/unbind 2>/dev/null && echo "unbound 0-0001"
sleep 1
echo 0-0001 > /sys/bus/i2c/drivers/i2c_hid_of/bind && echo "bound 0-0001"
for i in $(seq 1 20); do
	grep -lqx "hid-over-i2c 0603:6E0C" /sys/class/input/*/device/name 2>/dev/null && break
	sleep 0.5
done
insmod "$MOD" mode=4 && echo "insmod sunstone_mt_fix mode=4 ok"
sleep 1
grep -E 'N: Name' /proc/bus/input/devices | grep -iE 'sunstone|0603'
grep hid-over-i2c /proc/interrupts | awk '{print "ctp irqs", $2}'
dmesg | grep -E 'i2c_hid|sunstone_mt_fix' | tail -3
