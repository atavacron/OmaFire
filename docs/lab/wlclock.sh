#!/bin/bash
# wlclock.sh <uid> [seconds] - open a clock terminal with WAYLAND_DEBUG=1, then count per-second
# wl_surface.commit requests and wl_callback.done events from it (is the client or the
# compositor the one that stops?).
uid=${1:-0}
secs=${2:-12}
user=$(id -nu "$uid")
clock=/tmp/sunstone-clock.sh
log=/tmp/wlclock-$uid.log
printf '#!/bin/bash\nwhile :; do date +%%T.%%N; sleep 0.2; done\n' >"$clock"
chmod 755 "$clock"
rm -f "$log"
su "$user" -c "export XDG_RUNTIME_DIR=/run/user/$uid HYPRLAND_INSTANCE_SIGNATURE=\$(ls -t /run/user/$uid/hypr | head -1); \
	hyprctl dispatch 'hl.dsp.exec_cmd(\"env WAYLAND_DEBUG=1 foot -T wlclock $clock 2>$log\")'" </dev/null >/dev/null
sleep 3
for i in $(seq "$secs"); do
	a=$(grep -c 'wl_surface#[0-9]*\.commit' "$log" 2>/dev/null)
	b=$(grep -c 'wl_callback#[0-9]*\.done' "$log" 2>/dev/null)
	o=$(awk '/disp_ovl/{print $2}' /proc/interrupts)
	sleep 1
	echo "t=$i commits+$(( $(grep -c 'wl_surface#[0-9]*\.commit' "$log")-a )) frame_done+$(( $(grep -c 'wl_callback#[0-9]*\.done' "$log")-b )) vblank_irq+$(( $(awk '/disp_ovl/{print $2}' /proc/interrupts)-o ))"
done
echo "--- last protocol lines:"
grep -E 'commit|callback|frame' "$log" | tail -6 | cut -c1-140
