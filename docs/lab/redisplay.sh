#!/bin/bash
# redisplay.sh — redo the warm-boot display bring-up on a live system whose rails are now on:
# stop the session, rerun sunstone-display-up.sh (panel reload + CTP re-probe), then touch + session.
systemctl stop sunstone-session
for i in $(seq 1 20); do pgrep -x Hyprland >/dev/null || break; sleep 0.5; done
if pgrep -x Hyprland >/dev/null; then
	echo "Hyprland did not exit:"; ps -o pid,stat,wchan:30,comm -C Hyprland; exit 1
fi
echo "session stopped"
# Stopping mt-fix re-probes the CTP itself, so it must happen before display-up's re-probe.
systemctl stop sunstone-mt-fix
/usr/local/bin/sunstone-display-up.sh 2>&1 | grep -E "FATAL|WARN|loaded with|re-probed|DONE"
systemctl start sunstone-mt-fix; echo "mt-fix: $(systemctl is-active sunstone-mt-fix)"
systemctl start sunstone-session; sleep 12
tail -2 /var/log/sunstone-session.log
grep hid-over-i2c /proc/interrupts | awk '{print "ctp irqs", $2}'
dmesg | grep -E "i2c_hid|init nt|prepare:" | tail -4 | cut -c1-120
