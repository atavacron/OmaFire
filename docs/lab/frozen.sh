#!/bin/bash
# frozen.sh <uid> - is the compositor still presenting frames?
# Opens a terminal that repaints 5x/s, then samples the primary plane's fb id.
# Only read this state while the session is merely stalled: after a hung commit
# (e.g. DPMS off) the debugfs read blocks in D-state and takes the shell with it.
uid=${1:-0}
user=$(id -nu "$uid")
state=/sys/kernel/debug/dri/1/state
clock=/tmp/sunstone-clock.sh
fb() { awk '/^plane\[/{p=0} /plane-0/{p=1} p && /fb=/{print $1; exit}' "$state"; }
printf '#!/bin/bash\nwhile :; do date +%%T.%%N; sleep 0.2; done\n' >"$clock"
chmod 755 "$clock"
su "$user" -c "export XDG_RUNTIME_DIR=/run/user/$uid HYPRLAND_INSTANCE_SIGNATURE=\$(ls -t /run/user/$uid/hypr | head -1); \
	hyprctl dispatch 'hl.dsp.exec_cmd(\"foot $clock\")'" </dev/null >/dev/null
sleep 4
pgrep -f "$clock" >/dev/null || { echo "NO CLOCK (terminal did not start)"; exit 1; }
seen=$(for i in 1 2 3 4 5 6; do fb; sleep 0.5; done | sort -u | wc -l)
if [ "$seen" -gt 1 ]; then echo "LIVE ($seen fbs)"; else echo "FROZEN (1 fb)"; fi
