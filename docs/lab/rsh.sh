#!/usr/bin/env bash
# rsh.sh - run a shell command on the tablet over the USB ACM console, print clean output.
#
#   bash docs/lab/rsh.sh 'uname -a'
#   bash docs/lab/rsh.sh --long 'dmesg | tail -50'      # longer wait (secs), default 6
#
# The console echoes the typed line and interleaves OSC 3008 shell-integration
# escape bytes, so we bracket the command with unique markers and print only what
# falls between them. Long lines are fine here (the 1800-char truncation noted in
# deploy-module.sh applies to the *input* line discipline); keep commands short.
set -uo pipefail
R=.
WAIT=6
if [ "${1:-}" = "--long" ]; then WAIT=${2:-25}; shift 2; fi
CMD=${1:?usage: rsh.sh [--long secs] '<command>'}
[ -n "$CMD" ] || { echo "empty command" >&2; exit 2; }

M="R$(od -An -N2 -tu2 /dev/urandom | tr -d ' ')"
export ACM_DEV=${ACM_DEV:-/dev/ttyACM1}
python3 "$R/docs/lab/acm.py" ctrlc >/dev/null 2>&1 || true
# shellcheck disable=SC2016
OUT=$(python3 "$R/docs/lab/acm.py" send "$CMD; echo ${M}rc=\$?" "$WAIT" 2>/dev/null)
printf '%s\n' "$OUT" \
	| sed -e 's/\x1b\][0-9]*;[^\x07\x1b]*\(\x07\|\x1b\\\)//g' -e 's/\r//g' \
	| awk -v m="$M" 'index($0,m){on=1;next} on' \
	| grep -v "^$M" || { echo "(no output)" >&2; }
