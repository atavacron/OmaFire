#!/usr/bin/env bash
# fetch-file.sh - copy a file OFF the tablet over the ACM console (the reverse of deploy-module.sh).
#
#   bash docs/lab/fetch-file.sh /sys/kernel/debug/hid/0018:0603:6E0C.0002/rdesc /tmp/rdesc.txt 22733
#
# The device has no network and the console is a canonical tty, so the file travels gzip+base64 in
# CHUNK-char pieces (see deploy-module.sh for why the chunk size is capped: a >1800-char line arrives
# truncated and hangs the shell in a quote-continuation, and it then swallows every following line).
# Pieces are delimited by markers so the shell's own echo of each `dd` can be discarded safely.
#
# Env: CHUNK (default 600), WAIT (secs per piece, default 0.6)
set -euo pipefail
R=.
DEV_PATH=${1:?usage: fetch-file.sh <device-path> <host-out-path> [bytes]}
OUT=${2:?usage: fetch-file.sh <device-path> <host-out-path> [bytes]}
BYTES=${3:-0}
CHUNK=${CHUNK:-600}
WAIT=${WAIT:-0.6}
TMP=$(mktemp -d /tmp/fetch-file.XXXXXX)
trap 'rm -rf "$TMP"' EXIT

SEND() { python3 "$R/docs/lab/acm.py" send "$1" "${2:-$WAIT}"; }

# Read with a STREAMING command, never `dd bs=1`: a foreground one-byte-at-a-time read of a debugfs
# file wedged the whole console (2026-09-17) -- the shell stopped executing commands, and only the
# tty's own echo came back, so recovery needed a physical power-cycle. `head -c`/`cat` read in one
# pass, and the staging pipeline runs in the BACKGROUND so a slow read can never block the shell.
if [ "$BYTES" -gt 0 ]; then
	SRC="head -c $BYTES $DEV_PATH"
else
	SRC="cat $DEV_PATH"
fi

echo "== gzip+base64 on the device (backgrounded)"
SEND "rm -f /tmp/fetch.b64 /tmp/fetch.done; ( $SRC 2>/dev/null | gzip -9c | base64 -w0 > /tmp/fetch.b64; echo done > /tmp/fetch.done ) & echo STAGING" 3
SZ=""
for _ in $(seq 1 40); do
	OUT1=$(SEND 'if [ -f /tmp/fetch.done ]; then echo SZ=$(wc -c < /tmp/fetch.b64); else echo PENDING; fi' 3)
	SZ=$(echo "$OUT1" | tr -d '\r' | grep -oE 'SZ=[0-9]+' | tail -1 | cut -d= -f2)
	[ -n "${SZ:-}" ] && break
	sleep 1
done
[ -n "${SZ:-}" ] || { echo "!! staging did not finish; last output:" >&2; echo "$OUT1" | tail -5 >&2; exit 2; }
NCHUNK=$(( (SZ + CHUNK - 1) / CHUNK ))
echo "   staged $SZ chars -> $NCHUNK pieces of $CHUNK"

: > "$TMP/b64"
for ((i = 0; i < NCHUNK; i++)); do
	piece=$(SEND "echo FCHUNK_START; dd if=/tmp/fetch.b64 bs=$CHUNK skip=$i count=1 2>/dev/null; echo; echo FCHUNK_END" "$WAIT" \
		| tr -d '\r' | awk '/FCHUNK_START/{f=1;next} /FCHUNK_END/{f=0} f' | tr -d '\n')
	[ -n "$piece" ] || { echo "!! empty piece $i/$NCHUNK" >&2; exit 3; }
	printf '%s' "$piece" >> "$TMP/b64"
	(( (i + 1) % 10 == 0 )) && printf '   piece %d/%d\n' "$((i + 1))" "$NCHUNK"
done
echo "   piece $NCHUNK/$NCHUNK"

echo "== decoding on the host"
base64 -d < "$TMP/b64" | gunzip > "$OUT" || { echo "!! decode failed (bad base64 or gzip stream)" >&2; exit 4; }
printf '%s\n' "$OUT"
wc -c < "$OUT"
