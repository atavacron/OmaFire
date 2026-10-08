#!/bin/bash
# qsdebug.sh start|stop|report — run the Omarchy shell under WAYLAND_DEBUG (uid 1000)
# to see which input events quickshell receives. `stop` restores the normal launcher.
export XDG_RUNTIME_DIR=/run/user/1000
export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t $XDG_RUNTIME_DIR/hypr | head -1)
LOG=/tmp/qs-wl.log
case "$1" in
start)
	pkill -f omarchy-launch-shell; pkill -x quickshell; sleep 2
	runuser -u alarm -- env XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR HYPRLAND_INSTANCE_SIGNATURE=$HYPRLAND_INSTANCE_SIGNATURE \
		hyprctl dispatch "hl.dsp.exec_cmd(\"QS_DISABLE_FILE_WATCHER=1 WAYLAND_DEBUG=1 quickshell -n -p /usr/share/omarchy/shell > $LOG 2>&1\")"
	sleep 8; pgrep -a quickshell; wc -l $LOG ;;
stop)
	pkill -x quickshell; sleep 2
	runuser -u alarm -- env XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR HYPRLAND_INSTANCE_SIGNATURE=$HYPRLAND_INSTANCE_SIGNATURE \
		hyprctl dispatch 'hl.dsp.exec_cmd("/usr/share/omarchy/bin/omarchy-launch-shell")'
	sleep 8; pgrep -a quickshell ;;
report)
	echo "== globals bound"; grep -oE 'wl_registry#[0-9]+\.bind\([0-9]+, "[a-z_0-9]+"' $LOG | grep -E 'tablet|seat|pointer' | sort -u
	echo "== input event counts"
	for e in zwp_tablet_tool_v2.*down zwp_tablet_tool_v2.*up zwp_tablet_tool_v2.*proximity_in zwp_tablet_tool_v2.*motion \
		wl_pointer.*enter wl_pointer.*motion wl_pointer.*button wl_touch; do
		printf '%-40s %s\n' "$e" "$(grep -cE "$e" $LOG)"; done
	echo "== last tablet/pointer events"; grep -E 'zwp_tablet_tool_v2|wl_pointer' $LOG | grep -vE 'motion|frame' | tail -12 | cut -c1-140 ;;
esac
