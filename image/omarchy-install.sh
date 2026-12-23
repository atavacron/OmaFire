#!/bin/bash
# omarchy-install.sh USER - Omarchy's own install steps for the image's user, run inside the
# rootfs chroot by build-rootfs.sh's omarchy phase (installed as /root/omarchy-install.sh).
#
# omarchy-arm's install.sh does these on a running machine after its package step; the image
# installs packages from image/packages*.txt instead, so only the steps after that are replayed
# here, in install.sh's order (see its "Install the files the omarchy-settings package would
# own" step onwards). The tablet's own p26 had install.sh run on it (2026-09-05, its
# /var/log/omarchy-install.log), so this is what makes the image match it:
#   /etc/omarchy.conf; install/arm/settings.sh (Omarchy's /etc drop-ins incl. sudoers.d,
#   /usr/lib/environment.d, session file, user units, /usr/bin/omarchy-* links, /etc/skel);
#   seed-home.sh (the user existed before /etc/skel was seeded); omarchy-apply-system (theme,
#   PAM, ssh, services, firewall, hardware, sddm config, pacman); SSH allowed from local
#   networks through the firewall it arms; omarchy-provision-user (per-user theme, browser,
#   git, xcompose, mise).
# Left out, as on the tablet: the keyboard step (no hardware keyboard declared; defaults to us)
# and sddm, which apply-system enables and this disables again (the tablet logs alarm in on
# tty1, overlay getty@tty1 autologin).
set -euo pipefail
user=${1:?usage: omarchy-install.sh USER}
home=$(getent passwd "$user" | cut -d: -f6)
export OMARCHY_PATH=/usr/share/omarchy
export OMARCHY_INSTALL=$OMARCHY_PATH/install

as_user() {
	runuser -u "$user" -- env -i HOME="$home" USER="$user" LOGNAME="$user" LANG=C.UTF-8 \
		PATH="$OMARCHY_PATH/bin:/usr/local/bin:/usr/bin" OMARCHY_PATH="$OMARCHY_PATH" \
		OMARCHY_INSTALL="$OMARCHY_INSTALL" bash -euo pipefail -c "$1"
}

echo "== /etc/omarchy.conf"
printf 'export OMARCHY_PATH="%s"\n' "$OMARCHY_PATH" > /etc/omarchy.conf

echo "== settings.sh"
bash "$OMARCHY_INSTALL/arm/settings.sh"
# settings.sh copies every Hyprland toggle into /etc/skel, including the laptop
# 1:1 single-window ratio. On this panel that centers a lone window as a square
# (1000x600 logical landscape; measured 574x574). Drop it before the home is seeded.
rm -f /etc/skel/.local/state/omarchy/toggles/hypr/single-window-aspect-ratio.lua

echo "== seed $home from /etc/skel"
as_user "source $OMARCHY_INSTALL/arm/seed-home.sh; omarchy_arm_seed_home $home"
# Its first pass backs up what it replaces (the stock shell files); an image has no user data
# worth keeping, and the backups would ship to every install.
find "$home" -name '*.omarchy-arm.bak' -delete
# A re-run seeds a home that already has the laptop toggle. seed-home does not
# delete files that are no longer in skel, so remove it here too.
rm -f "$home/.local/state/omarchy/toggles/hypr/single-window-aspect-ratio.lua"

echo "== omarchy-apply-system"
# Its firewall step (and the SSH rule below) run ufw, which asks iptables for its version even
# while only writing rule files; iptables-nft cannot reach nf_tables under qemu-user ("Protocol not supported"). Point
# iptables at the legacy binary until the SSH rule below is written, then put the links back
# (the tablet's kernel runs nft).
declare -A xtables
for t in iptables ip6tables; do xtables[$t]=$(readlink "/usr/bin/$t"); done
restore_xtables() { for t in "${!xtables[@]}"; do ln -sfn "${xtables[$t]}" "/usr/bin/$t"; done; }
trap restore_xtables EXIT
for t in "${!xtables[@]}"; do ln -sfn xtables-legacy-multi "/usr/bin/$t"; done
# On a fresh tree ufw is off; a re-run finds it marked on by the last run, and then every ufw
# rule is applied live, which the chroot cannot. firewall.sh marks it on again at its end.
[[ -f /etc/ufw/ufw.conf ]] && sed -i 's/^ENABLED=yes/ENABLED=no/' /etc/ufw/ufw.conf
"$OMARCHY_PATH/bin/omarchy-apply-system" --install-user "$user" --first-install
# It enables sddm (display-manager.service); the tablet logs the user in on tty1 instead
# (overlay getty@tty1 autologin), as the tablet's own install has it.
systemctl disable sddm.service

echo "== SSH from local networks through the firewall"
# apply-system armed ufw to deny everything inbound from the next boot, and sshd is enabled (the
# ALARM base). Allow SSH from private networks only, as on the tablet (2026-10-08). This
# replaces the fork's omarchy_arm_keep_ssh_reachable, which allows the port from anywhere and
# cannot work here: with ufw marked enabled, "ufw allow" applies the rule live, and the chroot
# has no netfilter. Marked off for the writes, ufw only updates its rule files.
systemctl enable sshd.service
port=$(awk '/^[[:space:]]*Port[[:space:]]+[0-9]+/ { print $2; exit }' /etc/ssh/sshd_config)
port=${port:-22}
sed -i 's/^ENABLED=yes/ENABLED=no/' /etc/ufw/ufw.conf
for net in 192.168.0.0/16 10.0.0.0/8 172.16.0.0/12 fe80::/10 fd00::/8; do
	ufw allow from "$net" to any port "$port" proto tcp >/dev/null
done
sed -i 's/^ENABLED=no/ENABLED=yes/' /etc/ufw/ufw.conf
restore_xtables
trap - EXIT

echo "== omarchy-provision-user ($user)"
as_user "omarchy-provision-user --force"

echo "== $user/.config/hypr/hyprland.lua: load sunstone-tablet.lua"
# The overlay's ~/.config/hypr/sunstone-tablet.lua (squeekboard, autorotate, hyprgrass
# gestures, power key, lid, quick settings) must be required from the user's hyprland.lua
# after hypr.bindings (linux/sunstone-rootfs/README.md). Omarchy's template has no such
# line: the tablet's own install had it added (by hand, when the overlay was written), so
# the declarative image adds it here. Found missing 2026-12-18 on the first HEAD image:
# the desktop came up in native portrait, no auto-rotate, no on-screen keyboard.
hl="$home/.config/hypr/hyprland.lua"
[[ -f $hl ]] || { echo "omarchy-install: no $hl" >&2; exit 1; }
grep -qF 'require("hypr.sunstone-tablet")' "$hl" ||
	sed -i 's/^require("hypr\.bindings")$/require("hypr.bindings")\nrequire("hypr.sunstone-tablet")/' "$hl"
grep -qF 'require("hypr.sunstone-tablet")' "$hl" ||
	{ echo "omarchy-install: could not add the sunstone require to $hl" >&2; exit 1; }
chown "$user:$user" "$hl"

echo "== done"
