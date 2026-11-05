#!/bin/bash
# adopt-omarchy-checkout.sh REMOTE [BRANCH] - turn a copied /usr/share/omarchy into the clone
# itself, so Update > Omarchy (omarchy-update) can pull it. Run as root on the device.
#
# omarchy-arm's install.sh copies the checkout and drops its .git; the tablet's tree was deployed
# that way (2026-09-05) and by hand since. The image clones (build-rootfs.sh), so a fresh install
# needs none of this. omarchy-update-dev pulls the clone as root and replays
# install/arm/settings.sh; omarchy-update-available compares HEAD with the remote's branch head.
#
#   adopt-omarchy-checkout.sh ssh://git@gitea.invalid:30009/user/omarchy-arm.git
#   OMARCHY_SSH_KEY=omarchy-arm-update adopt-omarchy-checkout.sh ssh://... branch
#
# OMARCHY_SSH_KEY: the file name of a read-only deploy key for a private remote, kept as
# ~/.ssh/NAME (0600) by every user who runs git on the clone: root (omarchy-update pulls) and the
# desktop user (omarchy-update-available asks the remote for the bar's update icon). ssh refuses a
# group-readable key, so one shared file is not an option. Gitea's host key must already be in
# /etc/omarchy-arm/known_hosts (ssh-keyscan -p PORT HOST).
#
# The swap is two renames under Omarchy's Hyprland reload guard, as install.sh does it: the
# session reads the tree the whole time, and a config reload landing on a half-copied tree drops
# Hyprland into emergency mode. Anything in the old tree that differs from the clone is listed
# first, and the old tree stays at /usr/share/omarchy.omarchy-arm.bak.
set -euo pipefail
remote=${1:?usage: adopt-omarchy-checkout.sh REMOTE [BRANCH]}
branch=${2:-sunstone-touch-notifications}
target=/usr/share/omarchy
staging=$target.omarchy-arm.new
[[ $EUID -eq 0 ]] || { echo "run as root" >&2; exit 1; }
[[ -d $target ]] || { echo "$target missing: run omarchy-arm's install.sh first" >&2; exit 1; }
if [[ -e $target/.git ]]; then echo "$target is already a git checkout"; exit 0; fi

ssh_command=""
if [[ -n ${OMARCHY_SSH_KEY:-} ]]; then
	[[ $OMARCHY_SSH_KEY == */* ]] && { echo "OMARCHY_SSH_KEY is a file name under ~/.ssh, not a path" >&2; exit 1; }
	[[ -r ~/.ssh/$OMARCHY_SSH_KEY ]] || { echo "~/.ssh/$OMARCHY_SSH_KEY unreadable" >&2; exit 1; }
	[[ -s /etc/omarchy-arm/known_hosts ]] || { echo "/etc/omarchy-arm/known_hosts missing (ssh-keyscan)" >&2; exit 1; }
	# Unexpanded ~: git runs this through the shell, so each user gets their own copy.
	ssh_command='ssh -i ~/.ssh/'"$OMARCHY_SSH_KEY"' -o IdentitiesOnly=yes -o UserKnownHostsFile=/etc/omarchy-arm/known_hosts -o StrictHostKeyChecking=yes -o BatchMode=yes'
	export GIT_SSH_COMMAND=$ssh_command
fi

echo "== clone $remote ($branch) to $staging"
rm -rf "$staging"
# Shallow: the fork's history is 1.2 GB against a 77 MB tree; pulls deepen it as they go.
GIT_TERMINAL_PROMPT=0 git clone -q --depth 1 --branch "$branch" "$remote" "$staging"
[[ -z $ssh_command ]] || git -C "$staging" config core.sshCommand "$ssh_command"
chown -R root:root "$staging"
echo "   $(git -C "$staging" rev-parse --short HEAD) $(git -C "$staging" log -1 --format=%s)"

echo "== what the current tree has that the clone does not (kept in $target.omarchy-arm.bak)"
diff -rq --exclude=.git "$target" "$staging" | sed 's/^/   /' || true

guard="$staging/bin/omarchy-hyprland-reload-guard"
[[ -x $guard ]] && "$guard" pause || true
trap '[[ -x $guard ]] && "$guard" resume || true' EXIT

echo "== swap"
rm -rf "$target.omarchy-arm.bak"
if [[ -L $target ]]; then rm -f "$target"; else mv "$target" "$target.omarchy-arm.bak"; fi
mv "$staging" "$target"
guard="$target/bin/omarchy-hyprland-reload-guard"

echo "== install/arm/settings.sh (commands, drop-ins, safe.directory)"
OMARCHY_PATH=$target bash "$target/install/arm/settings.sh"

echo "== done: $(OMARCHY_PATH=$target "$target/bin/omarchy-version")"
echo "   check as the user: omarchy-update-available; omarchy-channel-current"
