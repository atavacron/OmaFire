#!/bin/bash
# Run image/build-rootfs.sh inside a privileged Docker container, so the build needs no host root
# (chroot + bind mounts happen as root INSIDE the container) and no host sudo password. The host's
# qemu-aarch64 binfmt_misc registration (F flag) is a kernel feature shared with the container, so
# aarch64 pacman/makepkg run transparently in the chroot without qemu present in the container.
# This is the reproducible entry point for building the shareable-image rootfs on an x86_64 host.
# See docs/IMAGE.md.
#
#   image/build-rootfs-docker.sh [PHASE[,PHASE...]]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PHASES="${1:-base,prep,sync,pkgs,custom,omarchy,overlay,finish}"

exec docker run --rm --privileged \
	-v "$ROOT:/work" \
	-e BUILD=/work/build \
	-e DL=/work/linux/dl \
	debian:trixie \
	bash -euo pipefail -c '
		export DEBIAN_FRONTEND=noninteractive
		apt-get update -qq
		apt-get install -y -qq libarchive-tools zstd curl ca-certificates coreutils git >/dev/null
		exec /work/image/build-rootfs.sh "'"$PHASES"'"
	'
