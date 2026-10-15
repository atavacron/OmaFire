#!/bin/bash
# Build the sunstone (Fire Max 11) Omarchy root filesystem declaratively, from a stock Arch Linux
# ARM aarch64 base plus this repo's manifests. Stage 1 of the shareable image (docs/IMAGE.md).
#
# This is the *source of truth* for the rootfs: everything on it traces to image/ + packaging/ +
# linux/sunstone-rootfs/ + the omarchy-arm pin. It does NOT snapshot the live p26 (which carries
# hand-grown cruft); it rebuilds the rootfs from scratch so a release is reproducible.
#
# WHERE IT RUNS: an x86_64 host with qemu-aarch64 registered in binfmt_misc with the F (fix-binary)
# flag — then aarch64 pacman/makepkg run transparently inside the chroot. On a native aarch64 host
# it runs without qemu. It needs root (chroot + bind mounts); run with sudo. It never talks to the
# tablet and never touches a block device — the output is a tarball.
#
#   sudo image/build-rootfs.sh [PHASE[,PHASE...]]
#
# Phases (default: all), idempotent, resumable:
#   base     extract the ALARM aarch64 base tarball into $ROOTFS
#   prep     resolv.conf, pacman-key, enable core/extra/alarm/aur, set the mirror
#   sync     pacman -Syu   (bring the base current)
#   pkgs     pacman -S --needed the repo manifest (image/packages.txt)
#   custom   build packaging/* and install them (image/packages-custom.txt)
#   omarchy  clone omarchy-arm at the pinned commit into /usr/share/omarchy and run its install
#   overlay  lay down linux/sunstone-rootfs/ with its documented install/cp -P rules
#   finish   enable the boot services, clean the pacman cache, write the zstd tarball + sha256
#
# Env: ROOTFS (default build/rootfs), OUT (default build/sunstone-rootfs.tar.zst),
#      MIRROR (ALARM mirror), JOBS. See docs/IMAGE.md.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="$ROOT/image"
BUILD="${BUILD:-$ROOT/build}"
ROOTFS="${ROOTFS:-$BUILD/rootfs}"
DL="${DL:-$ROOT/linux/dl}"
OUT="${OUT:-$BUILD/sunstone-rootfs.tar.zst}"
ALARM_TAR="$DL/ArchLinuxARM-aarch64-latest.tar.gz"
ALARM_URL="${ALARM_URL:-http://ca.us.mirror.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz}"
MIRROR="${MIRROR:-http://mirror.archlinuxarm.org/\$arch/\$repo}"
PHASES="${1:-base,prep,sync,pkgs,custom,omarchy,overlay,finish}"

OMARCHY_REPO="$(awk '$1=="repo"{print $2}' "$IMAGE/omarchy.pin")"
OMARCHY_BRANCH="$(awk '$1=="branch"{print $2}' "$IMAGE/omarchy.pin")"
OMARCHY_COMMIT="$(awk '$1=="commit"{print $2}' "$IMAGE/omarchy.pin")"

[[ $EUID -eq 0 ]] || { echo "need root (chroot + bind mounts); run with sudo" >&2; exit 1; }
want() { [[ ",$PHASES," == *",$1,"* ]]; }
log()  { printf '\n==> %s\n' "$*"; }

# Run a command in the (emulated) aarch64 chroot with the API filesystems bound.
in_chroot() {
	mount --bind /dev     "$ROOTFS/dev"
	mount --bind /dev/pts "$ROOTFS/dev/pts"
	mount -t proc  proc    "$ROOTFS/proc"
	mount -t sysfs sys     "$ROOTFS/sys"
	mount -t tmpfs tmpfs   "$ROOTFS/tmp"
	cp --remove-destination /etc/resolv.conf "$ROOTFS/etc/resolv.conf"  # ALARM ships a dangling symlink
	trap 'umount -R "$ROOTFS/dev" "$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/tmp" 2>/dev/null || true' RETURN
	chroot "$ROOTFS" /usr/bin/env -i \
		HOME=/root TERM="$TERM" PATH=/usr/local/sbin:/usr/local/bin:/usr/bin \
		LANG=C.UTF-8 /bin/bash -euo pipefail -c "$*"
}

if want base; then
	log "base: extract ALARM aarch64 into $ROOTFS"
	[[ -s "$ALARM_TAR" ]] || { mkdir -p "$DL"; curl -fL --retry 3 -o "$ALARM_TAR" "$ALARM_URL"; }
	rm -rf "$ROOTFS"; mkdir -p "$ROOTFS"
	# ALARM dirs are 0555; bsdtar as root preserves them without the user-tar failure.
	bsdtar -xpf "$ALARM_TAR" -C "$ROOTFS"
fi

if want prep; then
	log "prep: pacman keyring and repos"
	# ALARM ships core/extra/alarm/aur already; just set the mirror and (re)init the keyring.
	echo "Server = $MIRROR" > "$ROOTFS/etc/pacman.d/mirrorlist"
	# pacman's Landlock/alpm-user sandbox is unavailable under the emulated container chroot
	# (no Landlock, cannot switch to the alpm user), so disable it for the build.
	grep -qx DisableSandbox "$ROOTFS/etc/pacman.conf" || \
		sed -i '/^\[options\]/a DisableSandbox' "$ROOTFS/etc/pacman.conf"
	# pacman can't statvfs the cachedir mount through the bind-mounted chroot ("could not
	# determine cachedir mount point" -> false "not enough free disk space"); disable the check.
	sed -i 's/^CheckSpace/#CheckSpace/' "$ROOTFS/etc/pacman.conf"
	in_chroot '
		pacman-key --init
		pacman-key --populate archlinuxarm
	'
fi

if want sync; then
	log "sync: pacman -Syu"
	in_chroot 'pacman -Syu --noconfirm'
fi

if want pkgs; then
	log "pkgs: install the repo manifest (image/packages.txt)"
	# in_chroot mounts a tmpfs over /tmp, so pass the list inline rather than via a staged file.
	mapfile -t PKGS < <(grep -vE '^#|^$' "$IMAGE/packages.txt")
	in_chroot "pacman -S --needed --noconfirm ${PKGS[*]}"
fi

if want custom; then
	log "custom: build packaging/* (image/packages-custom.txt)"
	# makepkg refuses to run as root; ALARM ships the 'alarm' user. We copy each package dir in,
	# build as alarm, and install the resulting *.pkg.tar.* as root.
	# NOTE: linux-sunstone29-modules needs the kernel build tree and _build=29; it is the one
	#       package that cannot be built from packaging/ alone — see docs/IMAGE.md. Built on the
	#       tablet / kernel tree and dropped into $BUILD/prebuilt-pkgs/ for this phase to install.
	in_chroot '
		pacman -S --needed --noconfirm base-devel git
		id -u builder >/dev/null 2>&1 || useradd -m builder
	'
	install -D -m0755 "$IMAGE/build-one-pkg.sh" "$ROOTFS/root/build-one-pkg.sh"
	for p in optee-client piper-tts-sunstone squeekboard-sunstone ttfx; do
		[[ -d "$ROOT/packaging/$p" ]] || { echo "  skip $p (no packaging dir)"; continue; }
		install -d -m0755 "$ROOTFS/home/builder"
		[[ -e "$ROOTFS/home/builder/$p/PKGBUILD" ]] || cp -a "$ROOT/packaging/$p" "$ROOTFS/home/builder/$p"
		in_chroot "/root/build-one-pkg.sh $p"
	done
	# Prebuilt packages that cannot be built in this chroot (kernel modules).
	if compgen -G "$BUILD/prebuilt-pkgs/*.pkg.tar.*" >/dev/null; then
		mkdir -p "$ROOTFS/root/prebuilt"          # /root is not shadowed by the tmpfs on /tmp
		cp "$BUILD"/prebuilt-pkgs/*.pkg.tar.* "$ROOTFS/root/prebuilt/"
		in_chroot 'pacman -U --noconfirm /root/prebuilt/*.pkg.tar.*'
	else
		echo "  WARNING: no $BUILD/prebuilt-pkgs/ — linux-sunstone29-modules not installed."
	fi
fi

if want omarchy; then
	log "omarchy: install $OMARCHY_BRANCH @ $OMARCHY_COMMIT into /usr/share/omarchy"
	# Prefer the local pinned checkout (tools/omarchy-arm): it is the exact pinned commit and
	# needs no Gitea credentials. Fall back to a network clone only if it is absent.
	LOCAL_OMARCHY="$ROOT/tools/omarchy-arm"
	if [[ -d "$LOCAL_OMARCHY/.git" ]]; then
		HAVE=$(git -C "$LOCAL_OMARCHY" rev-parse HEAD 2>/dev/null || echo unknown)
		[[ "$HAVE" == "$OMARCHY_COMMIT"* ]] || echo "  NOTE: local omarchy-arm HEAD is $HAVE (pin $OMARCHY_COMMIT); copying the working tree as-is"
		rm -rf "$ROOTFS/usr/share/omarchy"
		mkdir -p "$ROOTFS/usr/share"
		cp -a "$LOCAL_OMARCHY" "$ROOTFS/usr/share/omarchy"
	else
		in_chroot "rm -rf /usr/share/omarchy
			git clone --branch $OMARCHY_BRANCH '$OMARCHY_REPO' /usr/share/omarchy
			git -C /usr/share/omarchy checkout $OMARCHY_COMMIT"
	fi
	# Omarchy's own installer expects an interactive first user; on the tablet it was adapted to
	# the 'alarm' ALARM user. The applicable install steps are driven from first-boot setup
	# (Stage 3) rather than here, so the image stays user-agnostic. See docs/IMAGE.md.
fi

if want overlay; then
	log "overlay: lay down linux/sunstone-rootfs/"
	# Most files install 0644 to the same path; the getty symlinks must be copied with cp -P,
	# and the scripts under bin/sbin are executable. linux/sunstone-rootfs/README.md is the
	# per-file source of truth — this mirrors its install rules.
	( cd "$ROOT/linux/sunstone-rootfs"
	  find . -type d        -exec install -d -m0755 "$ROOTFS/{}" \;
	  find . -type l        -exec cp -P {} "$ROOTFS/{}" \;             # /dev/null getty symlinks
	  find . -type f ! -path './README.md' | while read -r f; do
		case "$f" in
			*/bin/*|*/sbin/*) install -D -m0755 "$f" "$ROOTFS/$f" ;;
			*)                install -D -m0644 "$f" "$ROOTFS/$f" ;;
		esac
	  done )
fi

if want finish; then
	log "finish: enable boot services, clean, tar"
	in_chroot '
		systemctl enable getty@tty1.service
		systemctl enable NetworkManager.service
		yes | pacman -Scc >/dev/null 2>&1 || true
		rm -f /etc/sudoers.d/builder
	'
	mkdir -p "$(dirname "$OUT")"
	log "writing $OUT"
	( cd "$ROOTFS" && bsdtar -cpf - . ) | zstd -T0 -19 -o "$OUT" -f
	sha256sum "$OUT" | tee "$OUT.sha256"
	du -sh "$ROOTFS"
fi

log "done: phases [$PHASES]"
