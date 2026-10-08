#!/usr/bin/env bash
# Wait until the tablet ACM console actually answers (a getty, not just the gadget).
#
# /dev/ttyACM0 existing is NOT enough: g_serial is builtin and enumerates with no
# userspace. After a long USB unplug, systemd serial-getty@ttyGS0 can hit StartLimit
# and stay failed while the gadget is still up. This waits for `echo SUNSTONE_SHELL_UP`
# to come back as its own line.
#
# usage: wait-shell.sh [timeout_minutes]   (default 30)
set -uo pipefail
R=.
MIN=${1:-30}
deadline=$(( $(date +%s) + MIN * 60 ))
SENTINEL=SUNSTONE_SHELL_UP

# Export ACM_DEV to the tty bound to g_serial 0525:a4a7.
# A QinHeng 1a86:55d3 dongle owns /dev/ttyACM0 while the Fire is unplugged,
# so the tablet lands on ttyACM1. A preset ACM_DEV is kept only when it is
# that gadget; otherwise we search.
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

ping_shell() {
	tablet_acm || return 1
	python3 "$R/docs/lab/acm.py" ctrlc >/dev/null 2>&1 || true
	local out
	out=$(python3 "$R/docs/lab/acm.py" send "echo $SENTINEL" 4 2>/dev/null || true)
	# OSC 3008 shell-integration bytes sit on the same line as the sentinel, so -x misses it.
	printf '%s\n' "$out" | grep -q "$SENTINEL"
}

while [ "$(date +%s)" -lt "$deadline" ]; do
	if ping_shell; then
		echo "SHELL_UP $(date)"
		exit 0
	fi
	sleep 5
done
echo "TIMEOUT: no shell within ${MIN}m" >&2
exit 1
