#
# ~/.bash_profile
#

[[ -f ~/.bashrc ]] && . ~/.bashrc

# Fire Max 11: start the Omarchy session (Hyprland under uwsm) on the tty1 autologin.
if [ -z "${WAYLAND_DISPLAY:-}" ] && [ "$(tty)" = /dev/tty1 ]; then
	uwsm check may-start -v >"$XDG_RUNTIME_DIR/uwsm-may-start.log" 2>&1
	exec uwsm start -g -1 -e -D Hyprland hyprland.desktop >"$XDG_RUNTIME_DIR/uwsm-start.log" 2>&1
fi
