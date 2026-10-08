#!/usr/bin/env bash
# Wait for the tablet's console to come back after a power loss.
#
# The USB ACM gadget is created by our own initramfs (linux/initramfs/init: configfs g1 + acm.usb0 +
# a getty on /dev/ttyGS0), so it reappears by itself ~t=14s into every boot of OUR kernel — no action
# needed on the tablet. This waits for /dev/ttyACM0 and then captures the state that matters after an
# abrupt power loss: uptime, boot log, power supplies, our modules, DRM/touch enumeration.
# Read-only: it sends nothing that changes device state.
#
# usage: reconnect-watch.sh [timeout_minutes]   (default 90)
set -uo pipefail
R=.
MIN=${1:-90}
OUT="$R/docs/lab/reconnect-$(date +%Y%m%d-%H%M%S).log"
deadline=$(( $(date +%s) + MIN * 60 ))
echo "waiting up to ${MIN}m for 0525:a4a7 (started $(date))" | tee -a "$OUT"
# A QinHeng 1a86:55d3 dongle owns /dev/ttyACM0 while the Fire is unplugged.
# Export ACM_DEV to whichever tty the tablet's g_serial actually bound.
tablet_acm() {
	local dev base sys tty
	if [ -n "${ACM_DEV:-}" ] && [ -c "$ACM_DEV" ]; then
		base=$(basename "$ACM_DEV")
		sys=$(readlink -f "/sys/class/tty/$base/device" 2>/dev/null || true)
		if [ -n "$sys" ]; then
			sys=$(dirname "$sys")
			if [ "$(cat "$sys/idVendor" 2>/dev/null)" = "0525" ] \
			   && [ "$(cat "$sys/idProduct" 2>/dev/null)" = "a4a7" ]; then
				return 0
			fi
		fi
	fi
	for dev in /sys/bus/usb/devices/*; do
		[ -f "$dev/idVendor" ] || continue
		[ "$(cat "$dev/idVendor" 2>/dev/null)" = "0525" ] || continue
		[ "$(cat "$dev/idProduct" 2>/dev/null)" = "a4a7" ] || continue
		tty=$(find "$dev" -name 'ttyACM*' -printf '%f\n' 2>/dev/null | head -1)
		[ -n "$tty" ] && [ -c "/dev/$tty" ] || return 1
		export ACM_DEV="/dev/$tty"
		return 0
	done
	return 1
}

while [ "$(date +%s)" -lt "$deadline" ]; do
	if tablet_acm; then
		sleep 6 # let the getty attach before we type at it
		{
			echo "== reconnected $(date)"
			lsusb | grep -i 0525
			python3 "$R/docs/lab/acm.py" send 'uptime; cat /proc/version' 12
			python3 "$R/docs/lab/acm.py" send 'dmesg | head -30' 12
			echo "-- power supplies --"
			python3 "$R/docs/lab/acm.py" send 'ls /sys/class/power_supply/ 2>/dev/null || echo NO-POWER-SUPPLY' 10
			echo "-- modules + panel load --"
			python3 "$R/docs/lab/acm.py" send 'lsmod | grep -E "panel_pwr|sunstone|gpio_shared"; for p in vdo_mode dcs_tail madctl; do echo -n "$p="; cat /sys/module/panel_pwr_nt36523b/parameters/$p 2>/dev/null; done' 12
			echo "-- display + input --"
			python3 "$R/docs/lab/acm.py" send 'cat /sys/class/drm/card*/card*/status 2>/dev/null | head -4' 10
			python3 "$R/docs/lab/acm.py" send 'grep -E "^N:|^H:" /proc/bus/input/devices | head -12' 10
		} >>"$OUT" 2>&1
		echo "RECONNECTED — capture written to $OUT"
		exit 0
	fi
	sleep 5
done
echo "TIMEOUT: no 0525:a4a7 within ${MIN}m (capture: $OUT)" | tee -a "$OUT"
exit 1
