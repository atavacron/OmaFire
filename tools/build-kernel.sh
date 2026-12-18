#!/bin/bash
# build-kernel.sh - build the sunstone kernel #29 (the one the tablet boots) from
# a pristine Linux v7.2.3 tree plus this repo's patches and config. Host only;
# never touches a tablet.
#
#   tools/build-kernel.sh [PHASE[,PHASE...]]
#
# Phases (default: all), idempotent, resumable:
#   fetch   check out v7.2.3 into $KSRC (gitignored linux/upstream/) if absent
#   patch   apply linux/kernel-29/0000-0004 in order (0000 = the sunstone base:
#           every change the live #19-era tree carried; 0001-0004 = the later
#           per-kernel patches, no file overlap). Refuses to patch a dirty tree.
#   config  install k29.config
#   kernel  make Image modules  (O=$BUILD, the documented reproducible env)
#   extra   out-of-tree drivers from linux/sunstone-mods/ into $STAGE/extra/
#   tar     stage the modules tar the linux-sunstone29-modules PKGBUILD consumes
#
# Env: KSRC (default linux/upstream), BUILD (default linux/build29),
#      STAGE (default linux/stage29), JOBS, CROSS_COMPILE (default aarch64-linux-gnu-).
#
# The DTB is NOT built here: the boot image's device tree is compiled from the
# repo's own board file by tools/build-sunstone-dtb.sh (the tree carries no
# sunstone DTS on purpose; see docs/DTB-PORT.md). Image is then packed with
# tools/mk-boot-v2.py. See linux/kernel-29/README.md for the record.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KSRC="${KSRC:-$ROOT/linux/upstream}"
K="${K:-$ROOT/linux/kernel-29}"
BUILD="${BUILD:-$ROOT/linux/build29}"
STAGE="${STAGE:-$ROOT/linux/stage29}"
JOBS="${JOBS:-$(nproc)}"
CROSS="${CROSS_COMPILE:-aarch64-linux-gnu-}"
TAG=v7.2.3
PHASES="${1:-fetch,patch,config,kernel,extra,tar}"
# The release string the BUILT kernel reports (include/config/kernel.release). It is
# not derivable from the config alone: CONFIG_LOCALVERSION_AUTO=y appends -dirty to a
# tree with uncommitted changes, which the patch phase always leaves, so the modules
# land under 7.2.3-sunstone29-dirty (what the PKGBUILD's _kver and the tablet have).
# Before the kernel phase the config's LOCALVERSION is the best estimate.
kver_of_config() { local v; v=$(sed -nE 's/^CONFIG_LOCALVERSION="(.*)"/\1/p' "$1" 2>/dev/null); echo "7.2.3${v}"; }
KVER() {
	if [[ -s $BUILD/include/config/kernel.release ]]; then cat "$BUILD/include/config/kernel.release"
	else kver_of_config "$K/k29.config"; fi
}

want() { [[ ",$PHASES," == *",$1,"* ]]; }
log()  { printf '\n==> %s\n' "$*"; }
die()  { echo "$*" >&2; exit 1; }

# The reproducible build identity the kernels were built with (kernel-27 README).
export KBUILD_BUILD_VERSION=1
export KBUILD_BUILD_TIMESTAMP="Mon Oct 12 03:00:00 EDT 2026"
export KBUILD_BUILD_USER=user
export KBUILD_BUILD_HOST=buildhost

if want fetch; then
	log "fetch: v7.2.3 at $KSRC"
	if git -C "$KSRC" rev-parse --git-dir >/dev/null 2>&1; then
		git -C "$KSRC" fetch -q --tags origin 2>/dev/null || true
	else
		mkdir -p "$(dirname "$KSRC")"
		git clone -q https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git "$KSRC"
	fi
	git -C "$KSRC" checkout -q --detach "$TAG"
fi

if want patch; then
	log "patch: $K/000{0..4} onto $(git -C "$KSRC" describe --tags --exact-match HEAD 2>/dev/null || echo '?')"
	# Ask git, not the filesystem: a worktree's .git is a file (gitdir: ...), not a dir.
	git -C "$KSRC" rev-parse --git-dir >/dev/null 2>&1 || die "$KSRC is not a git checkout (run the fetch phase)"
	[[ -z $(git -C "$KSRC" status --porcelain --untracked-files=no) ]] \
		|| die "$KSRC has local modifications; run 'git -C $KSRC checkout -- .' first (a half-patched tree builds the wrong kernel)"
	shopt -s nullglob
	patches=("$K"/000[0-4]-*.patch)
	[[ ${#patches[@]} -eq 5 ]] || die "expected 5 patches 0000-0004 in $K, found ${#patches[@]}"
	for p in "${patches[@]}"; do
		git -C "$KSRC" apply --check "$p" 2>/dev/null && { git -C "$KSRC" apply "$p"; echo "  $(basename "$p")"; } \
			|| die "$(basename "$p") does not apply: the tree is not pristine $TAG, or the patch stack drifted"
	done
fi

if want config; then
	log "config: k29.config -> $BUILD/.config (LOCALVERSION=$(kver_of_config "$K/k29.config" | sed 's/^7.2.3//'))"
	mkdir -p "$BUILD"
	cp "$K/k29.config" "$BUILD/.config"
	# Silence new-symbol prompts without changing the pinned answer for any known one.
	# `yes |` raises SIGPIPE when make closes stdin; under pipefail that is fatal, so the
	# pipeline's status is make's alone.
	{ yes '' || true; } | make -C "$KSRC" O="$BUILD" ARCH=arm64 CROSS_COMPILE="$CROSS" oldconfig >/dev/null
	# oldconfig may add defaults for symbols the config never named; that must not
	# change the saved answers. A differing line means k29.config is no longer the config.
	# Excepted: the three toolchain-version stamps (CC/GCC/PAHOLE), which record the
	# compiler that built the running kernel, not a kernel setting. They move with the
	# host's cross toolchain (GCC 16.1.0 built #29; a 16.2.0 host writes 16.2.0) and the
	# tablet's modules carry no MODVERSIONS, so the difference is harmless.
	strip_tc() { grep -vE '^#|^$' "$1" | grep -vE '^CONFIG_(CC_VERSION_TEXT|GCC_VERSION|PAHOLE_VERSION)=' | sort; }
	if ! diff <(strip_tc "$K/k29.config") <(strip_tc "$BUILD/.config") >/dev/null; then
		diff <(strip_tc "$K/k29.config") <(strip_tc "$BUILD/.config") | head -20
		die "$BUILD/.config diverged from k29.config after oldconfig; reconcile k29.config first"
	fi
fi

if want kernel; then
	log "kernel: Image + modules ($JOBS jobs)"
	[[ -s $BUILD/.config ]] || die "no $BUILD/.config (run the config phase)"
	make -C "$KSRC" O="$BUILD" ARCH=arm64 CROSS_COMPILE="$CROSS" -j"$JOBS" Image modules
	ls -l "$BUILD/arch/arm64/boot/Image"
fi

if want extra; then
	log "extra: the four out-of-tree drivers the package ships -> $BUILD/extra/"
	# M= builds need the kernel's Module.symvers (modpost resolves every exported
	# symbol against it); only the kernel phase produces it. `make prepare` alone
	# gives headers but a flood of "undefined!" modpost errors.
	[[ -s $BUILD/.config ]] || die "no build yet (run the kernel phase)"
	[[ -s $BUILD/Module.symvers ]] || die "no $BUILD/Module.symvers: the kernel phase has not built modules here (prepare is not enough)"
	mkdir -p "$BUILD/extra"
	# Only these four: they are what linux-sunstone29-modules carries (and what the
	# tablet has under /usr/lib/modules/<kver>/extra/). The other ~30 dirs under
	# sunstone-mods/ are bring-up probes kept for the record, not shipped modules.
	for m in panel_sunstone sunstone_battery mc3416 goodix_fp_tee; do
		d="$ROOT/linux/sunstone-mods/$m"
		[[ -f $d/Makefile ]] || die "no Makefile for $m"
		make -C "$KSRC" O="$BUILD" ARCH=arm64 CROSS_COMPILE="$CROSS" M="$d" modules >/dev/null
		ko=$(ls "$d"/*.ko 2>/dev/null | head -1) || true
		[[ -n $ko ]] || die "$m built no .ko"
		"${CROSS}strip" --strip-debug "$ko"
		cp "$ko" "$BUILD/extra/${m}.ko"
		echo "  $m"
	done
	ls "$BUILD/extra/"
fi

if want tar; then
	log "tar: stage $(KVER) modules + extra/ -> the tar the PKGBUILD consumes"
	[[ -d $BUILD ]] || die "no build (run the kernel phase)"
	kver=$(KVER)
	rm -rf "$STAGE"
	make -C "$KSRC" O="$BUILD" ARCH=arm64 CROSS_COMPILE="$CROSS" INSTALL_MOD_PATH="$STAGE" INSTALL_MOD_STRIP=1 modules_install >/dev/null
	mkdir -p "$STAGE/lib/modules/$kver/extra"
	[[ -d $BUILD/extra ]] && cp "$BUILD/extra"/*.ko "$STAGE/lib/modules/$kver/extra/" || true
	# depmod runs on the tablet from the package hook; the tar is only the staged tree.
	out="$ROOT/packaging/linux-sunstone-modules/modules-$kver.tar"
	tar --sort=name --mtime="2026-10-14 00:00:00 UTC" --owner=user --group=user \
		-C "$STAGE/lib/modules" -cf "$out" "$kver"
	sha256sum "$out"
	echo "  -> packaging/linux-sunstone-modules/PKGBUILD expects this name; put its sha256 in the 29) case"
fi

log "done: $(KVER)"
