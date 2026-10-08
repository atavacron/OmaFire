#!/usr/bin/env bash
# push-big.sh - bulk file push host -> device over the ACM console, via quoted
# heredoc batches. For files where push-file.sh's 600-char/1-send-per-chunk loop
# would take days (112k sends for a 48MB image; ~2.2k here).
#
# Recipe source: GrokOS CHECKPOINT-20260916-late-commit.md —
#   "Serial line discipline chops >~4K single lines: transfer ONLY via heredoc
#    with <=500-col lines (fold -w 500 | split -l 60), append to *.b64, decode,
#    verify by sha256 (framing adds ~700 ignorable bytes)."
# Verification discipline: push-file.sh (sha256 BOTH sides is the real gate;
# failures counted, never `set -e`-abort; capture the WHOLE reply, grep -o 64-hex).
#
# usage: docs/lab/push-big.sh <host-file> <device-path> [mode]
#   ~3h for a 48MB file (serial floor: payload + line echo at ~11.5KB/s each way).
#   Run in background; ONE console reader only - no acm.py use while this runs.
set -uo pipefail

ACMPY="$(cd "$(dirname "$0")" && pwd)/acm.py"
FOLD=500
PER_SEND=60
MARK='PUSHBIG_EOF_7f3a'
WORK=$(cd "$(dirname "$0")" && pwd)/work

SRC=${1:?usage: push-big.sh <host-file> <device-path> [mode]}
DST=${2:?usage: push-big.sh <host-file> <device-path> [mode]}
MODE=${3:-}

[ -f "$SRC" ] || { echo "no such file: $SRC" >&2; exit 2; }
[ -f "$ACMPY" ] || { echo "missing console driver: $ACMPY" >&2; exit 2; }

mkdir -p "$WORK"
B64="$WORK/$(basename "$SRC").fold.b64"
host_sha=$(sha256sum <"$SRC" | cut -d' ' -f1)

echo "== folding $(stat -c %s "$SRC") bytes -> $B64"
base64 -w $FOLD <"$SRC" >"$B64"
total=$(wc -l <"$B64")
sends=$(( (total + PER_SEND - 1) / PER_SEND ))
echo "== $total lines, $sends heredoc sends (this is the long part)"

failed=0
send() { # send <cmd> <wait>
	if ! timeout 90 python3 "$ACMPY" send "$1" "${2:-10}" >/dev/null 2>&1; then
		failed=$((failed + 1))
		echo "!! send failed (count=$failed), line $2 marker" >&2
	fi
}

send "rm -f /tmp/push-big.b64; echo STARTED" 5

i=0
n=0
while IFS= read -r line; do
	printf '%s\n' "$line" >>"$WORK/.batch"
	n=$((n + 1))
	if [ "$n" -ge $PER_SEND ]; then
		i=$((i + 1))
		batch=$(cat "$WORK/.batch")
		cmd=$(printf "cat >> /tmp/push-big.b64 <<'%s'\n%s\n%s" "$MARK" "$batch" "$MARK")
		send "$cmd" 12
		: >"$WORK/.batch"
		n=0
		[ $((i % 25)) -eq 0 ] && echo "   ... $i/$sends sends ($failed failed)"
	fi
done <"$B64"
if [ "$n" -gt 0 ]; then
	i=$((i + 1))
	batch=$(cat "$WORK/.batch")
	cmd=$(printf "cat >> /tmp/push-big.b64 <<'%s'\n%s\n%s" "$MARK" "$batch" "$MARK")
	send "$cmd" 12
fi
rm -f "$WORK/.batch"
echo "== $i sends done ($failed failed), decoding + verifying on device"

decode="base64 -d /tmp/push-big.b64 > $DST"
[ -n "$MODE" ] && decode="$decode && chmod $MODE $DST"
decode="$decode && sha256sum $DST | cut -d' ' -f1"

result=$(timeout 120 python3 "$ACMPY" send "$decode" 60 2>&1) || true
dev_sha=$(printf '%s' "$result" | tr -d '\r' | grep -oE '[0-9a-f]{64}' | tail -1)

if [ -n "$dev_sha" ] && [ "$dev_sha" = "$host_sha" ]; then
	echo "== sha256 verified on device: ${host_sha:0:24}…"
	timeout 60 python3 "$ACMPY" send "rm -f /tmp/push-big.b64 $B64" 5 >/dev/null 2>&1 || true
	rm -f "$B64"
	exit 0
fi

echo "!! sha mismatch: host=${host_sha:0:24}… device=${dev_sha:-EMPTY}…" >&2
echo "!! device reply was: $result" >&2
exit 1
