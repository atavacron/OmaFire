#!/bin/bash
# Build and install one custom package inside the (emulated) aarch64 chroot, as root. Called by
# image/build-rootfs.sh's `custom` phase, once per packaging/<name>. Kept separate so the logic is
# readable rather than escaped into an in_chroot string.
#
#   build-one-pkg.sh <pkgdir-name> [pkgname...]
#       e.g. squeekboard-sunstone; dir is /home/builder/<name>. With pkgnames, install only those
#       split packages (default: every package the PKGBUILD builds).
#
# The chroot filesystem is nosuid, so makepkg's own sudo-based dependency install cannot escalate.
# We therefore install build+runtime deps as root here, then build as the unprivileged `builder`
# user with -f (no -s). A package already built for this version is reused (fast resume). Conflicting installed
# packages (the PKGBUILD's conflicts=()) are removed before install, since pacman -U will not
# auto-remove a conflict under --noconfirm.
set -euo pipefail

p="$1"
shift
only=("$@")
dir="/home/builder/$p"

cd "$dir"

# The version the PKGBUILD builds now. Resume works per version: a bumped pkgrel (e.g.
# squeekboard-sunstone 6.2 -> 6.3) is rebuilt and installed, not skipped as "installed".
ver=$( (set +e; source ./PKGBUILD >/dev/null 2>&1; echo "${epoch:+$epoch:}$pkgver-$pkgrel") )

# Fast resume: this version already installed in the rootfs (pkgname == dir name for all our
# custom packages).
if [[ $(pacman -Q "$p" 2>/dev/null | awk '{print $2}') == "$ver" ]]; then
	echo "  $p $ver already installed, skipping"
	exit 0
fi

# Read a dep/conflict array from the PKGBUILD, stripping version constraints, without letting the
# PKGBUILD's own quirks abort us.
arr() { ( set +e; source ./PKGBUILD >/dev/null 2>&1; eval 'printf "%s\n" "${'"$1"'[@]}"' ) | sed 's/[<>=].*//' | sed '/^$/d' | sort -u; }

deps=$( { arr makedepends; arr checkdepends; arr depends; } | sort -u)
[ -n "$deps" ] && pacman -S --needed --noconfirm --asdeps $deps || true

if ! compgen -G "$dir/*-$ver-*.pkg.tar.*" >/dev/null; then
	chown -R builder:builder "$dir"
	su - builder -c "cd '$dir' && makepkg -f --noconfirm --nodeps --skippgpcheck"
fi

for c in $(arr conflicts); do
	pacman -Qq "$c" >/dev/null 2>&1 && pacman -Rdd --noconfirm "$c" || true
done

if (( ${#only[@]} )); then
	files=()
	for n in "${only[@]}"; do
		# name-pkgver-pkgrel-arch: the three dash-separated fields after the name.
		f=$(compgen -G "$dir/$n-$ver-*.pkg.tar.*" | grep -E "/$n-[^-]+-[^-]+-[^-]+\.pkg\.tar\." || true)
		[[ $(grep -c . <<<"$f") -eq 1 && -n $f ]] || { echo "  $p: no single package for $n" >&2; exit 1; }
		files+=("$f")
	done
	pacman -U --noconfirm "${files[@]}"
else
	pacman -U --noconfirm "$dir"/*-"$ver"-*.pkg.tar.*
fi
