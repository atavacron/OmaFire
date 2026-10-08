#!/bin/bash
# ctpirq.sh [secs] — is the touch controller (i2c-hid 0603:6E0C) still interrupting?
S=${1:-10}
echo "== uptime $(cut -d' ' -f1 /proc/uptime)s"
dmesg | grep -E 'sunstone_mt_fix|i2c_hid|i2c-hid|hid-generic|hid-multitouch' | tail -6
grep -iE 'i2c_hid|hid|0603|ctp|touch' /proc/interrupts
a=$(grep -iE 'i2c_hid|0603' /proc/interrupts | awk '{s=0; for(i=2;i<=9;i++) s+=$i; print s}' | head -1)
echo "== touch the screen repeatedly for ${S}s now"
sleep $S
b=$(grep -iE 'i2c_hid|0603' /proc/interrupts | awk '{s=0; for(i=2;i<=9;i++) s+=$i; print s}' | head -1)
echo "== ctp irqs in ${S}s: $((b-a))"
dmesg | grep sunstone_mt_fix | tail -3
