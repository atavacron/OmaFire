#!/bin/bash
# Smoke-test the built sunstone rootfs under QEMU 'virt' (aarch64): does the userland boot systemd?
# This exercises the rootfs (systemd, units, the overlay), NOT the tablet kernel — it boots the
# stock Arch Linux ARM linux-aarch64 kernel the rootfs already carries, since the tablet's own
# kernel targets device hardware that QEMU virt does not model. Part of the shareable image
# (docs/IMAGE.md, Stage 1).
#
#   image/qemu-boot-test.sh [image|boot|all]   (default all)
#     image  build build/sunstone-test.img (ext4) from build/rootfs via mkfs.ext4 -d (in Docker,
#            as root, so mode-600 files are readable)
#     boot   boot that image under QEMU virt, headless, log in on the console and check the boot
#            (image/qemu-console-check.py; env QEMU_USER/QEMU_PASS/QEMU_ALLOW_FAILED)
#     release  boot the release's own ext4 (build/release/userdata.raw, image/make-release.sh with
#            KEEP_RAW=1) on a disk 6 GiB larger than it, so sunstone-grow-root has to grow it, as
#            on a tablet's userdata; boot needs build/qemu-boot from an earlier 'image' run
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${BUILD:-$ROOT/build}"
ROOTFS="${ROOTFS:-$BUILD/rootfs}"
IMG="${IMG:-$BUILD/sunstone-test.img}"
# QEMU runs as the host user; the rootfs /boot files are mode-600 root, so by default use
# readable copies under build/qemu-boot (image/qemu-boot-test.sh extracts them via Docker).
# Override KERNEL/INITRD to point elsewhere.
KERNEL="${KERNEL:-$BUILD/qemu-boot/Image}"
# Default to the virtio-capable initramfs the image stage regenerates (the rootfs's own
# mkinitcpio initramfs is autodetect-built and lacks virtio-blk, so QEMU can't see the disk).
INITRD="${INITRD:-$BUILD/qemu-boot/initramfs-qemu.img}"
CONSOLE_LOG="${CONSOLE_LOG:-$BUILD/qemu-console.log}"
STAGE="${1:-all}"
TIMEOUT="${TIMEOUT:-900}"  # first boot generates the pacman key under emulation

do_image() {
	echo "==> building $IMG from $ROOTFS (mkfs.ext4 -d, in Docker)"
	rm -f "$IMG"
	docker run --rm --privileged -v "$ROOT:/work" debian:trixie bash -euo pipefail -c '
		export DEBIAN_FRONTEND=noninteractive
		apt-get update -qq; apt-get install -y -qq e2fsprogs >/dev/null
		truncate -s 15G /work/'"$(basename "$BUILD")"'/sunstone-test.img
		# -d populates the fs from a directory without mounting; run as root to read all files.
		mkfs.ext4 -q -F -L sunstone-root -d /work/'"$(basename "$BUILD")"'/rootfs \
			/work/'"$(basename "$BUILD")"'/sunstone-test.img
		# The rootfs /boot kernel+initramfs are mode-600 root and the initramfs is autodetect-built
		# (no virtio-blk). Extract a readable kernel and regenerate a virtio-capable initramfs so
		# QEMU can see the virtio disk.
		b=/work/'"$(basename "$BUILD")"'; r="$b/rootfs"
		mkdir -p "$b/qemu-boot"
		cp "$r/boot/Image" "$b/qemu-boot/Image"
		mount --bind /dev "$r/dev"; mount -t proc proc "$r/proc"; mount -t sysfs sys "$r/sys"
		kver=$(ls "$r/usr/lib/modules" | grep ARCH | head -1)
		cat > "$r/tmp/qemu.conf" <<EOF
MODULES=(virtio virtio_pci virtio_blk virtio_scsi virtio_net ext4)
BINARIES=()
FILES=()
HOOKS=(base udev block filesystems fsck)
EOF
		# Config and output both in the rootfs /tmp and removed afterwards: this stage runs after
		# build-rootfs.sh finish, so anything left here would ship in the next tarball.
		trap "rm -f $r/tmp/qemu.conf $r/tmp/initramfs-qemu.img; umount -R $r/dev $r/proc $r/sys 2>/dev/null || true" EXIT
		chroot "$r" mkinitcpio -k "$kver" -c /tmp/qemu.conf -g /tmp/initramfs-qemu.img
		cp "$r/tmp/initramfs-qemu.img" "$b/qemu-boot/initramfs-qemu.img"
		chown '"$(id -u):$(id -g)"' "$b/qemu-boot/"* ; chmod 644 "$b/qemu-boot/"*
	'
	ls -lh "$IMG" "$BUILD/qemu-boot/"
}

do_boot() {
	echo "==> booting $IMG under QEMU virt (timeout ${TIMEOUT}s), console -> $CONSOLE_LOG"
	[[ -f "$KERNEL" && -f "$INITRD" ]] || { echo "missing kernel/initrd in $ROOTFS/boot" >&2; exit 1; }
	# Root by label so we do not depend on virtio enumeration order; rw so systemd can run.
	# -snapshot: the base image is root-owned/read-only; writes go to a discarded temp overlay,
	# so the test needs only read access and never mutates the image.
	# Logs in on the serial console once the prompt appears and checks the finished boot: system
	# state, failed units, the first-boot pacman keyring. A prompt alone is not a pass (the
	# vendor-DT unit once failed silently after it).
	TIMEOUT="$TIMEOUT" python3 "$ROOT/image/qemu-console-check.py" "$CONSOLE_LOG" -- \
		qemu-system-aarch64 \
		-machine virt -cpu cortex-a72 -smp 2 -m 2048 -nographic -snapshot \
		-kernel "$KERNEL" -initrd "$INITRD" \
		-append "root=/dev/vda rw console=ttyAMA0 systemd.unit=multi-user.target rootwait" \
		-drive file="$IMG",if=none,format=raw,id=hd0 \
		-device virtio-blk-device,drive=hd0 \
		-netdev user,id=n0 -device virtio-net-device,netdev=n0
}

case "$STAGE" in
	image) do_image ;;
	boot)  do_boot ;;
	all)   do_image; do_boot ;;
	release)
		raw="$BUILD/release/userdata.raw"
		[[ -f $raw ]] || { echo "no $raw: run KEEP_RAW=1 image/make-release.sh" >&2; exit 1; }
		IMG="$BUILD/qemu-grow.img"
		cp --reflink=auto --sparse=always "$raw" "$IMG"
		truncate -s +6G "$IMG"
		trap 'rm -f "$IMG"' EXIT
		do_boot ;;
	*) echo "usage: $0 [image|boot|all|release]" >&2; exit 2 ;;
esac
