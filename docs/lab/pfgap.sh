#!/bin/bash
# pfgap.sh [log] - with AQ_TRACE=1, list buffer commits that got no page-flip event
# before the next commit, plus a few trace lines after each one.
L=${1:-$(ls -t /run/user/0/hypr/*/hyprland.log | head -1)}
echo "log: $L"
echo "commits=$(grep -c 'Committed a buffer' "$L") pf_events=$(grep -c 'pf event' "$L")"
grep -nE 'pf event|Committed a buffer' "$L" | awk -F: '
	{ t = ($0 ~ /Committed/) ? "C" : "P" }
	t == "C" && prev == "C" { print "no pf event for commit at line " pl }
	{ prev = t; pl = $1 }
	END { if (prev == "C") print "no pf event (yet) for last commit at line " pl }'
last=$(grep -n 'Committed a buffer' "$L" | tail -1 | cut -d: -f1)
echo "--- after last commit (line $last), non-input lines:"
tail -n +"$last" "$L" | grep -vE 'libinput|EGL:' | head -15 | cut -c1-160
