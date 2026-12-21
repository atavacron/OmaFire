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
#   finish   enable the boot services, strip build-only state (builder user, pacman build
#            settings, the keyring), write the zstd tarball + sha256. It deletes the pacman
#            keyring, so re-run prep before any later sync/pkgs/custom on the same $ROOTFS.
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

# Unmount the chroot's API filesystems. Runs after every in_chroot and on EXIT: a RETURN trap
# never fires when set -e aborts inside the function, and a leftover bind of the host /dev under
# $ROOTFS is what the next run's rm -rf would then walk into.
chroot_umount() {
	local m
	for m in tmp sys proc dev/pts dev; do
		if mountpoint -q "$ROOTFS/$m"; then umount -R "$ROOTFS/$m" || umount -lR "$ROOTFS/$m" || true; fi
	done
}
trap chroot_umount EXIT

# True if anything is still mounted under $ROOTFS.
rootfs_has_mounts() { awk -v r="$ROOTFS/" 'index($2, r) == 1 { f = 1 } END { exit !f }' /proc/self/mounts; }

# Run a command in the (emulated) aarch64 chroot with the API filesystems bound.
in_chroot() {
	local rc=0
	mount --bind /dev     "$ROOTFS/dev"
	mount --bind /dev/pts "$ROOTFS/dev/pts"
	mount -t proc  proc    "$ROOTFS/proc"
	mount -t sysfs sys     "$ROOTFS/sys"
	mount -t tmpfs tmpfs   "$ROOTFS/tmp"
	cp --remove-destination /etc/resolv.conf "$ROOTFS/etc/resolv.conf"  # ALARM ships a dangling symlink
	chroot "$ROOTFS" /usr/bin/env -i \
		HOME=/root TERM="$TERM" PATH=/usr/local/sbin:/usr/local/bin:/usr/bin \
		LANG=C.UTF-8 /bin/bash -euo pipefail -c "$*" || rc=$?
	chroot_umount
	return "$rc"
}

if want base; then
	log "base: extract ALARM aarch64 into $ROOTFS"
	[[ -s "$ALARM_TAR" ]] || { mkdir -p "$DL"; curl -fL --retry 3 -o "$ALARM_TAR" "$ALARM_URL"; }
	chroot_umount
	rootfs_has_mounts && { echo "FATAL: still mounted under $ROOTFS; refusing rm -rf" >&2; exit 1; }
	rm -rf --one-file-system "$ROOTFS"; mkdir -p "$ROOTFS"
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
	# Split packages to install, where not all of them may be redistributed. The lessac voice's
	# dataset is non-commercial research only (packaging/piper-tts-sunstone/PKGBUILD), so the
	# image gets the public-domain ljspeech voice and the module is pointed at it below.
	declare -A ONLY=(
		[piper-tts-sunstone]="piper-tts-sunstone piper-voice-en-us-ljspeech-medium"
	)
	# Every packaging/ entry declared in packages-custom.txt, so a package added to the
	# manifest is built without a second edit here (rquickshare-sunstone was declared but
	# never built until 2026-12-18, when this list was still hand-written).
	# `|| true`: grep -v exits 1 when it filters everything (empty or modules-only
	# manifest), and under pipefail that would abort the script at this line.
	for p in $(awk '$1!~/^#/{print $2}' "$IMAGE/packages-custom.txt" | xargs -r -n1 basename | grep -v '^linux-sunstone' || true); do
		[[ -d "$ROOT/packaging/$p" ]] || { echo "  skip $p (no packaging dir)"; continue; }
		install -d -m0755 "$ROOTFS/home/builder"
		# Refresh the PKGBUILD and patches every run (a kept copy would build an old version);
		# packages already built in the directory stay for build-one-pkg.sh to reuse.
		mkdir -p "$ROOTFS/home/builder/$p"
		cp -a "$ROOT/packaging/$p/." "$ROOTFS/home/builder/$p/"
		if [[ $p == ttfx ]]; then
			ttfx_bin="$ROOT/vendor/ttfx/ttfx-0.5.0-aarch64-musl"
			[[ -f $ttfx_bin ]] || { echo "FATAL: missing vendored $ttfx_bin" >&2; exit 1; }
			cp "$ttfx_bin" "$ROOTFS/home/builder/$p/ttfx-0.5.0-aarch64-musl"
		fi
		in_chroot "/root/build-one-pkg.sh $p ${ONLY[$p]:-}"
	done
	in_chroot '
		if pacman -Qq piper-voice-en-us-lessac-medium >/dev/null 2>&1; then
			pacman -R --noconfirm piper-voice-en-us-lessac-medium
		fi
		c=/etc/speech-dispatcher/modules/piper-generic.conf
		[ ! -f "$c" ] || sed -i "s/en_US-lessac-medium/en_US-ljspeech-medium/g" "$c"
	'
	# Prebuilt packages that cannot be built in this chroot (kernel modules).
	if compgen -G "$BUILD/prebuilt-pkgs/*.pkg.tar.*" >/dev/null; then
		mkdir -p "$ROOTFS/root/prebuilt"          # /root is not shadowed by the tmpfs on /tmp
		cp "$BUILD"/prebuilt-pkgs/*.pkg.tar.* "$ROOTFS/root/prebuilt/"
		in_chroot 'pacman -U --noconfirm /root/prebuilt/*.pkg.tar.*'
	elif [[ -f "$ROOT/packaging/linux-sunstone-modules/modules-7.2.3-sunstone29-dirty.tar" ]]; then
		# build-kernel.sh's tar phase produced the modules tar; the package is only a
		# wrapper around it, so build+install it in the aarch64 chroot with the tar's
		# actual sha256 (the PKGBUILD pin is the tablet's hand-built tar).
		p=linux-sunstone29-modules
		mkdir -p "$ROOTFS/home/builder/$p"
		cp -a "$ROOT/packaging/linux-sunstone-modules/." "$ROOTFS/home/builder/$p/"
		sha=$(sha256sum "$ROOT/packaging/linux-sunstone-modules/modules-7.2.3-sunstone29-dirty.tar" | awk '{print $1}')
		sed -i -E "/^  29\)/ s/sha256sums=\('[0-9a-f]{64}'\)/sha256sums=('$sha')/" "$ROOTFS/home/builder/$p/PKGBUILD"
		in_chroot "/root/build-one-pkg.sh $p $p"
	else
		echo "  WARNING: no $BUILD/prebuilt-pkgs/ and no modules-7.2.3-sunstone29-dirty.tar — linux-sunstone29-modules not installed (run tools/build-kernel.sh first)."
	fi
fi

if want omarchy; then
	log "omarchy: install $OMARCHY_BRANCH @ $OMARCHY_COMMIT into /usr/share/omarchy"
	# OMARCHY_REPO is either a path in this repo (vendor/omarchy-arm, the default)
	# or a URL. The vendored snapshot is a plain tree; make it a git checkout on
	# the pinned branch so Omarchy's scripts see the repository they expect.
	OMARCHY_VENDOR="$ROOT/$OMARCHY_REPO"
	if [[ $OMARCHY_REPO != *://* && -d $OMARCHY_VENDOR ]]; then
		rm -rf "$ROOTFS/usr/share/omarchy"
		mkdir -p "$ROOTFS/usr/share"
		cp -a "$OMARCHY_VENDOR" "$ROOTFS/usr/share/omarchy"
		rm -rf "$ROOTFS/usr/share/omarchy/.git"
		rm -rf "$ROOTFS/usr/share/omarchy/"*.pkg.tar.*
		# cp -a preserves the host user; root then runs git init/commit, so make it root-owned.
		chown -R root:root "$ROOTFS/usr/share/omarchy"
		git -C "$ROOTFS/usr/share/omarchy" init -q
		git -C "$ROOTFS/usr/share/omarchy" checkout -q -B "$OMARCHY_BRANCH"
		git -C "$ROOTFS/usr/share/omarchy" add -A
		GIT_AUTHOR_NAME=user GIT_AUTHOR_EMAIL=you@example.com \
		GIT_COMMITTER_NAME=user GIT_COMMITTER_EMAIL=you@example.com \
		GIT_AUTHOR_DATE='2026-11-05T15:34:43Z' GIT_COMMITTER_DATE='2026-11-05T15:34:43Z' \
		git -C "$ROOTFS/usr/share/omarchy" commit -q -m "omarchy-arm $OMARCHY_COMMIT (vendored snapshot)"
		echo "  omarchy-arm vendored snapshot $OMARCHY_COMMIT ($OMARCHY_BRANCH)"
	# The legacy local checkout (tools/omarchy-arm, gitignored) and a network
	# clone remain supported for working against a fork before vendoring.
	elif [[ -d "$ROOT/tools/omarchy-arm/.git" ]] && git -C "$ROOT/tools/omarchy-arm" cat-file -e "$OMARCHY_COMMIT^{commit}" 2>/dev/null; then
		LOCAL_OMARCHY="$ROOT/tools/omarchy-arm"
		rm -rf "$ROOTFS/usr/share/omarchy"
		mkdir -p "$ROOTFS/usr/share"
		full=$(git -C "$LOCAL_OMARCHY" rev-parse "$OMARCHY_COMMIT^{commit}")
		git init -q "$ROOTFS/usr/share/omarchy"
		git -C "$ROOTFS/usr/share/omarchy" fetch -q --depth 1 "file://$LOCAL_OMARCHY" "$full"
		git -C "$ROOTFS/usr/share/omarchy" checkout -q -B "$OMARCHY_BRANCH" FETCH_HEAD
		echo "  omarchy-arm $(git -C "$ROOTFS/usr/share/omarchy" rev-parse --short HEAD) (pin $OMARCHY_COMMIT)"
	else
		in_chroot "rm -rf /usr/share/omarchy
			git clone --branch $OMARCHY_BRANCH '$OMARCHY_REPO' /usr/share/omarchy
			git -C /usr/share/omarchy reset -q --hard $OMARCHY_COMMIT"
	fi
	# Omarchy's own install steps after its package step, for the image's user (alarm): its /etc
	# and /usr files, alarm's home, system and user setup. Without them the image booted to a
	# login with no Omarchy session (found 2026-10-22). See image/omarchy-install.sh.
	install -D -m0755 "$IMAGE/omarchy-install.sh" "$ROOTFS/root/omarchy-install.sh"
	in_chroot '/root/omarchy-install.sh alarm'
fi

if want overlay; then
	log "overlay: lay down linux/sunstone-rootfs/"
	# Most files install 0644 to the same path; the getty symlinks must be copied with cp -P,
	# and the scripts under bin/sbin and the systemd-sleep hooks are executable; sudoers drop-ins
	# are 0440 (sudo ignores group/other-writable ones, and 0440 is what visudo leaves).
	# linux/sunstone-rootfs/README.md is the per-file source of truth — this mirrors its
	# install rules.
	# Dev-device-only files: one-shot migrations that log to and read from /root/lab, and the
	# mt7921s re-probe that races the module's own init since kernel #21 (README.md).
	local_only=(
		./usr/local/sbin/sunstone-session-switch
		./usr/local/sbin/sunstone-nm-switch
		./etc/systemd/system/sunstone-wifi-retry.service
	)
	( cd "$ROOT/linux/sunstone-rootfs"
	  # Create missing dirs only: install -d -m would also chmod existing ones (/home/alarm).
	  find . -type d | while read -r d; do [[ -d "$ROOTFS/$d" ]] || install -d -m0755 "$ROOTFS/$d"; done
	  find . -type l        -exec cp -P {} "$ROOTFS/{}" \;             # /dev/null getty symlinks
	  find . -type f ! -path './README.md' | while read -r f; do
		[[ " ${local_only[*]} " == *" $f "* ]] && continue
		case "$f" in
			*/bin/*|*/sbin/*|*/system-sleep/*) install -D -m0755 "$f" "$ROOTFS/$f" ;;
			./etc/sudoers.d/*) install -D -m0440 "$f" "$ROOTFS/$f" ;;
			*)                install -D -m0644 "$f" "$ROOTFS/$f" ;;
		esac
	  done )
	for f in "${local_only[@]}"; do rm -f "$ROOTFS/$f"; done
	# The overlay is installed as root; the autologin user must own its home (0700, as ALARM
	# ships it; an earlier overlay rule made it 0755, so set it rather than trust the tree).
	in_chroot 'chown -R alarm:alarm /home/alarm && chmod 0700 /home/alarm'
fi

if want finish; then
	log "finish: enable boot services, clean, tar"
	in_chroot '
		systemctl enable getty@tty1.service
		systemctl enable serial-getty@ttyGS0.service    # USB console = kernel console=ttyGS0 (g_serial)
		systemctl enable NetworkManager.service
		systemctl enable sunstone-usb-power.service       # 3 A input limit; else 500 mA charging
		systemctl enable sunstone-mesa-mtk-detile.service  # panfrost detile fix for video, or the fallback
		systemctl enable sunstone-vendor-dt-modules.service  # ConditionFirmware-gated
		systemctl enable sunstone-pacman-init.service
		systemctl enable sunstone-grow-root.service      # fill the userdata partition
		yes | pacman -Scc >/dev/null 2>&1 || true
		# Build-only state. The keyring holds a private master key every installed tablet would
		# trust, so each device makes its own on first boot (sunstone-pacman-init.service).
		if id -u builder >/dev/null 2>&1; then userdel -r builder; fi
		rm -rf /home/builder /root/build-one-pkg.sh /root/omarchy-install.sh /root/prebuilt /etc/pacman.d/gnupg
		sed -i "/^DisableSandbox$/d; s/^#CheckSpace/CheckSpace/" /etc/pacman.conf
		# Locally built packages that share a name with an AUR package: once yay exists (the first
		# AUR install builds it), Update > Omarchy runs yay -Sua, which would swap the AUR build in.
		# optee-client must stay 3.14 for the tablet secure world (OP-TEE 3.14).
		grep -q "^IgnorePkg" /etc/pacman.conf ||
			sed -i "s/^#IgnorePkg   =\$/IgnorePkg   = optee-client ttfx/" /etc/pacman.conf
		rm -f /boot/initramfs-qemu.img   # left by image/qemu-boot-test.sh
	'
	# The host resolv.conf in_chroot copied in; ALARM links it to systemd-resolved.
	ln -sfn /run/systemd/resolve/resolv.conf "$ROOTFS/etc/resolv.conf"
	find "$ROOTFS/tmp" -mindepth 1 -delete
	mkdir -p "$(dirname "$OUT")"
	log "writing $OUT"
	( cd "$ROOTFS" && bsdtar -cpf - . ) | zstd -T0 -19 -o "$OUT" -f
	( cd "$(dirname "$OUT")" && sha256sum "$(basename "$OUT")" | tee "$(basename "$OUT").sha256" )
	du -sh "$ROOTFS"
fi

log "done: phases [$PHASES]"
