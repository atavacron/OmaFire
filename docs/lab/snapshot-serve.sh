#!/bin/bash
# snapshot-serve.sh - serve ONE file-level snapshot of the live rootfs (tar.zst) to the desktop.
# Runs on the tablet as root. The desktop's firewall drops inbound, so the tablet listens and the
# desktop pulls:
#   tablet:  nohup setsid bash /root/lab/snapshot-serve.sh >/dev/null 2>&1 &
#   desktop: socat -u TCP:<lan-ip>:9477 - > rootfs-<date>.tar.zst
# range= limits the listener to the desktop: the archive holds secrets (WiFi PSK, ssh host keys).
set -o pipefail
DESKTOP=${DESKTOP:-<lan-ip>}
SELF=${SELF:-<lan-ip>}
PORT=${PORT:-9477}
LOG=/root/lab/snapshot-serve.log

echo "start $(date -u +%FT%TZ) uptime=$(cut -d' ' -f1 /proc/uptime)" >"$LOG"
sync
tar -C / --one-file-system --numeric-owner --xattrs --xattrs-include='*' --acls \
	-cpf - . 2>>"$LOG" \
	| zstd -T0 -3 -q \
	| socat -u - TCP-LISTEN:"$PORT",bind="$SELF",range="$DESKTOP"/32,reuseaddr
echo "exit tar/zstd/socat = ${PIPESTATUS[*]}  end $(date -u +%FT%TZ)" >>"$LOG"
