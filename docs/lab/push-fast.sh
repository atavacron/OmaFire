#!/usr/bin/env bash
# push-fast.sh - send a binary file host->device over the ACM console.
#
# MEASURED constraints on this console (2026-09-26, Fire Max 11 / GrokOS busybox):
#
#  1. acm.py always drains for its whole `secs` window and only then returns, so the wait
#     is pure cost. A trivial 8-byte send costs 12.46s. push-big.sh's 30KB-per-12s cadence
#     is 2.3h for a 15.6MB image, which is why this script exists.
#  2. MAX_ARG_STRLEN = 32 pages = 131072 bytes, so one argv entry (the whole heredoc
#     command) must stay under that. At 500-char base64 lines, 150 lines = 75.3KB.
#  3. Line length must stay <1800 chars or the device shell hangs in quote continuation
#     (CHECKPOINT-20260917-picture-probe.md). We use 500.
#  4. The device CANNOT absorb 100KB in 4s: that configuration silently lost 1.9MB of
#     2MB, and once the device stops draining, heredoc terminators get mangled and the
#     console wedges inside `cat`. 75KB in 3s is reliable. So: 75KB per batch, 8s wait,
#     and verify the accumulated byte count EVERY batch. A short read aborts immediately
#     instead of corrupting the file.
#  5. The device echoes the command back, which doubles the traffic. `stty -echo` halves
#     it; the trap below always restores echo.
#
# Resumable: the device's current partial size is read first and that many b64 lines are
# skipped, so an interrupted transfer continues instead of restarting.
#
# Integrity is decided by the final sha256, not by the waits.
#
# usage: docs/lab/push-fast.sh <host-file> <device-path> [octal-mode]
set -uo pipefail

ACMPY="$(cd "$(dirname "$0")" && pwd)/acm.py"
FOLD=500
LPB=${LPB:-150}          # 150*501 = 75150 bytes of b64 per argv
WAIT=${WAIT:-8}
MARK='PUSHFAST_EOF_7f3a'
NOECHO=${NOECHO:-1}

SRC=${1:?usage: push-fast.sh <host-file> <device-path> [mode]}
DST=${2:?usage: push-fast.sh <host-file> <device-path> [mode]}
MODE=${3:-}

[ -f "$SRC" ] || { echo "no such file: $SRC" >&2; exit 2; }
[ -f "$ACMPY" ] || { echo "missing console driver: $ACMPY" >&2; exit 2; }

WORK=$(mktemp -d "${PUSHFAST_WORKDIR:-${TMPDIR:-~/AI/_wifi-scratch}}/pushfast.XXXXXX")
B64="$WORK/payload.b64"
PART="$DST.b64part"

cleanup() {
	# Always give the operator a sane console back, even if we died mid-heredoc.
	timeout 30 python3 "$ACMPY" send "stty echo 2>/dev/null; echo PUSHFAST_GONE" 6 >/dev/null 2>&1
	rm -rf "$WORK"
}
trap cleanup EXIT

host_sha=$(sha256sum <"$SRC" | cut -d' ' -f1)
raw=$(stat -c %s "$SRC")
echo "== $(basename "$SRC"): $raw bytes, sha ${host_sha:0:16}…"

base64 -w $FOLD <"$SRC" >"$B64"
total=$(wc -l <"$B64")
full=$(( total * FOLD + total ))          # bytes of b64 if every line is full width
# exact b64 size: base64 output length is 4*ceil(raw/3) plus one newline per line
b64_len=$(( (raw + 2) / 3 * 4 + total ))
echo "== $total b64 lines, $b64_len b64 bytes total, ${LPB} lines/send, wait ${WAIT}s"

# The outer `timeout` must exceed acm.py's read window, or the driver is killed while still
# draining and returns an empty string - which reads exactly like a device that never
# answered. That is why a 120s wait here used to come back EMPTY even though the device
# had already finished the command in under a second.
send() { local w=${2:-8}; timeout $(( w + 30 )) python3 "$ACMPY" send "$1" "$w" 2>&1; }

# Bulk path: return the instant the device's own "SZ=" confirmation appears instead of
# burning a fixed window. ACKCAP is only a ceiling for a device that never answers.
ACKCAP=${ACKCAP:-25}
sendack() {
	timeout $(( $3 + 30 )) python3 "$ACMPY" sendack "$1" "$2" "$3" 2>&1
}

if [ "$NOECHO" = 1 ]; then
	send "stty -echo 2>/dev/null; echo ECHO_OFF" 6 >/dev/null
fi

# ---- resume point: how much has the device already got? ----
# Resume only on an exact line boundary. Line lengths are NOT uniform (the last base64
# line is short), so the boundary has to be found by accumulating real lengths - assuming
# a fixed 501-byte stride would declare a complete transfer "misaligned" and restart it.
have=0
if [ "${RESUME:-1}" = 1 ]; then
	probe=$(send "wc -c < $PART 2>/dev/null || echo 0" 8)
	have=$(printf '%s' "$probe" | grep -oE '[0-9]+' | tail -1)
	have=${have:-0}
fi
skip=0
if [ "$have" -gt 0 ]; then
	read -r skip aligned < <(awk -v have="$have" '
		{ cum += length($0) + 1; if (cum <= have) last = NR; if (cum == have) { last = NR; ok = 1 } }
		END { printf "%d %d\n", last + 0, ok + 0 }
	' "$B64")
	if [ "${aligned:-0}" != 1 ]; then
		echo "== device holds $have bytes, which is mid-line; restarting from 0"
		send "rm -f $PART" 6 >/dev/null
		have=0
		skip=0
	fi
fi
echo "== device already holds $have b64 bytes (line-aligned: $skip lines)"
if [ "$skip" -gt 0 ]; then
	echo "== resuming after line $skip of $total"
	tail -n +$((skip + 1)) "$B64" >"$WORK/.todo"
else
	cp "$B64" "$WORK/.todo"
	send "rm -f $PART" 6 >/dev/null
fi
sent=$have
exp=$have                   # exact cumulative b64 bytes we have appended so far
batch=0
: >"$WORK/.batch"
i=0
while IFS= read -r line; do
	printf '%s\n' "$line" >>"$WORK/.batch"
	i=$((i + 1))
	exp=$((exp + ${#line} + 1))     # exact: base64 wraps at 500, last line may be short
	[ "$i" -lt "$LPB" ] && continue
	batch=$((batch + 1))
	payload=$(cat "$WORK/.batch")
	want=$exp
	out=$(sendack "$(printf "cat >> %s <<'%s'\n%s\n%s\necho SZ=\$(wc -c < %s)" "$PART" "$MARK" "$payload" "$MARK" "$PART")" "SZ=" "$ACKCAP")
	got=$(printf '%s' "$out" | grep -oE 'SZ=[0-9]+' | tail -1 | cut -d= -f2)
	if [ -z "$got" ]; then
		# the device never got to the size echo - give it one chance to answer
		got=$(send "wc -c < $PART" 8 | grep -oE '[0-9]+' | tail -1)
	fi
	: >"$WORK/.batch"
	if [ -z "$got" ] || [ "$got" -lt "$want" ]; then
		echo "!! batch $batch: device has ${got:-NOTHING} b64 bytes, expected >= $want" >&2
		echo "!! stopping; rerun the same command to resume from $got" >&2
		exit 4
	fi
	sent=$got
	exp=$got                   # resync on the device's own count
	if [ $((batch % 10)) -eq 0 ]; then
		echo "   batch $batch  device_b64=$sent / $b64_len  ($(( sent * 100 / b64_len ))%)"
	fi
	i=0
done <"$WORK/.todo"
if [ "$i" -gt 0 ]; then
	batch=$((batch + 1))
	payload=$(cat "$WORK/.batch")
	want=$exp
	out=$(sendack "$(printf "cat >> %s <<'%s'\n%s\n%s\necho SZ=\$(wc -c < %s)" "$PART" "$MARK" "$payload" "$MARK" "$PART")" "SZ=" "$ACKCAP")
	got=$(printf '%s' "$out" | grep -oE 'SZ=[0-9]+' | tail -1 | cut -d= -f2)
	[ -z "$got" ] && got=$(send "wc -c < $PART" 8 | grep -oE '[0-9]+' | tail -1)
	if [ -z "$got" ] || [ "$got" -lt "$want" ]; then
		echo "!! final partial batch $batch: device has ${got:-NOTHING}, expected >= $want" >&2
		exit 4
	fi
	sent=$got
fi
echo "== $batch sends done, device holds $sent b64 bytes (host total $b64_len)"

decode="base64 -d $PART > $DST"
[ -n "$MODE" ] && decode="$decode && chmod $MODE $DST"
decode="$decode && sha256sum $DST | cut -d' ' -f1"
result=$(send "$decode" 45) || true
dev_sha=$(printf '%s' "$result" | tr -d '\r' | grep -oE '[0-9a-f]{64}' | tail -1)

if [ -n "$dev_sha" ] && [ "$dev_sha" = "$host_sha" ]; then
	echo "== sha256 VERIFIED on device: ${host_sha:0:24}…  ($raw bytes)"
	send "rm -f $PART" 8 >/dev/null
	exit 0
fi
echo "!! sha mismatch: host=${host_sha:0:24}… device=${dev_sha:-EMPTY}…" >&2
echo "!! device reply: ${result:0:300}" >&2
exit 1
