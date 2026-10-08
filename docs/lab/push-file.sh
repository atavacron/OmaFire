#!/usr/bin/env bash
# push-file.sh - send a text file from the host TO the device over the ACM console.
#
# Reverse of fetch-file.sh, and written for the same reason: hand-rolled one-liners doing this wedge
# the console (see CHECKPOINT-20260917-picture-probe.md §8). Two hard constraints it respects:
#
#   1. The canonical line discipline caps one input line at 4096 bytes, and lines >=1800 bytes hang
#      the shell in quote-continuation - so we chunk base64 at 600 characters.
#   2. Only ONE bounded reader may talk to ttyGS0. This script never starts a reader; it only sends,
#      via docs/lab/acm.py, which is the project's single console driver.
#
# usage: docs/lab/push-file.sh <host-file> <device-path> [octal-mode]
#
#     docs/lab/push-file.sh linux/rootfs/etc/systemd/system/sunstone-kiosk.service \
#                          /etc/systemd/system/sunstone-kiosk.service 644
#
# Verifies sha256 on both sides and exits non-zero on mismatch.
# NOTE: deliberately NOT `set -e`. A failing send() used to abort the whole script silently, which
# looked like a successful push that had printed no verification line - the worst possible failure
# mode for a transfer tool. Failures are counted and reported instead, and the sha comparison is the
# real gate.
set -uo pipefail

ACMPY="$(cd "$(dirname "$0")" && pwd)/acm.py"
CHUNK=600

SRC=${1:?usage: push-file.sh <host-file> <device-path> [mode]}
DST=${2:?usage: push-file.sh <host-file> <device-path> [mode]}
MODE=${3:-}

[ -f "$SRC" ] || { echo "no such file: $SRC" >&2; exit 2; }
[ -f "$ACMPY" ] || { echo "missing console driver: $ACMPY" >&2; exit 2; }

b64=$(base64 -w0 <"$SRC")
len=${#b64}
host_sha=$(sha256sum <"$SRC" | cut -d' ' -f1)

failed=0
send() {
	if ! timeout 60 python3 "$ACMPY" send "$1" "${2:-3}" >/dev/null; then
		echo "!! send failed: ${1:0:60}…" >&2
		failed=$((failed + 1))
	fi
}

printf '== %s -> %s (%d bytes, %d b64 chars, %d chunks)\n' \
	"$SRC" "$DST" "$(stat -c %s "$SRC")" "$len" "$(( (len + CHUNK - 1) / CHUNK ))"

send "rm -f /tmp/push.b64"
i=0
while [ "$i" -lt "$len" ]; do
	send "printf %s '${b64:$i:$CHUNK}' >> /tmp/push.b64"
	i=$((i + CHUNK))
done

decode="base64 -d /tmp/push.b64 > $DST"
[ -n "$MODE" ] && decode="$decode && chmod $MODE $DST"
# capture the WHOLE console reply, not just its last line: the last line is the shell prompt, so
# `tail -1` here made every successful push look like a mismatch (dev_sha empty -> exit 1).
result=$(timeout 60 python3 "$ACMPY" send "$decode && sha256sum $DST | cut -d' ' -f1" 8 2>&1) || true
dev_sha=$(printf '%s' "$result" | tr -d '\r' | grep -oE '[0-9a-f]{64}' | tail -1)

if [ -n "$dev_sha" ] && [ "$dev_sha" = "$host_sha" ]; then
	echo "== sha256 verified on the device: ${host_sha:0:24}…"
	[ -n "$MODE" ] && echo "== mode set to $MODE"
	[ "$failed" -gt 0 ] && echo "== note: $failed chunk send(s) reported failures but the file verified"
	timeout 60 python3 "$ACMPY" send "rm -f /tmp/push.b64" 3 >/dev/null || true
	exit 0
fi

echo "!! sha mismatch: host=${host_sha:0:24}… device=${dev_sha:0:24}…" >&2
echo "!! device output was: $result" >&2
exit 1
