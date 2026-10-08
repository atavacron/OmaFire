#!/usr/bin/env bash
# deploy-module.sh - ship a .ko to the tablet over the ttyGS0 console and load it.
#
#   bash docs/lab/deploy-module.sh linux/sunstone-mods/panel_pwr_nt36523b/panel_pwr_nt36523b.ko
#
# There is NO network on the device (only `lo`), so the only channel is the ACM console, whose line
# discipline is canonical: a single input line is capped at 4096 bytes. So the module travels as
# gzip + base64 in ~700-char appends, and the transfer is accepted only if the device's sha256 of
# the decoded file matches ours — the same base64+hash discipline used for the earlier scripts.
#
# MEASURED 2026-09-17: the usable single-line length on this console is *below* 1800 chars. An
# 1800-char `echo -n '<b64>' >> file` arrives truncated, leaving the shell in a quote-continuation
# (`>` prompt) that silently swallows every following line — which is what made two deploys fail
# with an empty file. 800 chars verified intact; 700 is the default for margin. If a transfer ever
# lands as 0 bytes, do NOT retry blind: send a lone `'` + newline to close the stuck quote first.
#
# Env: REMOTE=/tmp (staging dir), NO_LOAD=1 (transfer only), WAIT=0.4 (secs per chunk reply)
set -euo pipefail
R=.
KO=${1:?usage: deploy-module.sh <file.ko>}
REMOTE=${REMOTE:-/tmp}
CHUNK=${CHUNK:-700}
WAIT=${WAIT:-0.6}
NAME=$(basename "$KO")
[ -f "$KO" ] || { echo "no such module: $KO" >&2; exit 1; }

LOCAL_SHA=$(sha256sum "$KO" | cut -d' ' -f1)
B64=$(gzip -9c "$KO" | base64 -w0)
TOTAL=${#B64}
NCHUNK=$(( (TOTAL + CHUNK - 1) / CHUNK ))
echo "== $NAME: $(stat -c %s "$KO") B -> gzip+b64 $TOTAL chars in $NCHUNK chunks"
echo "   sha256 $LOCAL_SHA"

send() { python3 "$R/docs/lab/acm.py" send "$1" "${2:-$WAIT}" >/dev/null; }

echo "== staging on the device ($REMOTE/$NAME.b64)"
send "rm -f $REMOTE/$NAME.b64 $REMOTE/$NAME.ko; mkdir -p $REMOTE" 0.6

i=0
while [ $i -lt $NCHUNK ]; do
	part=${B64:$((i*CHUNK)):$CHUNK}
	send "echo -n '$part' >> $REMOTE/$NAME.b64" "$WAIT"
	i=$((i+1))
	printf '\r   chunk %d/%d' "$i" "$NCHUNK"
done
echo

echo "== decoding on the device + verifying sha256"
OUT=$(python3 "$R/docs/lab/acm.py" send "base64 -d $REMOTE/$NAME.b64 | gunzip > $REMOTE/$NAME; rm -f $REMOTE/$NAME.b64; sha256sum $REMOTE/$NAME" 6)
echo "$OUT"
if ! grep -q "$LOCAL_SHA" <<<"$OUT"; then
	echo "!! transfer FAILED (sha mismatch or decode error) — not loading" >&2
	exit 2
fi
echo "== sha256 verified on the device"

if [ "${NO_LOAD:-0}" = "1" ]; then
	echo "== NO_LOAD=1: transferred only"
	exit 0
fi
echo "== insmod"
python3 "$R/docs/lab/acm.py" send "insmod $REMOTE/$NAME && echo INSmod_OK; dmesg | tail -40" 6
