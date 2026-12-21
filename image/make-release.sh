#!/bin/bash
# make-release.sh - the flashable release: build/release/ with the boot image, the root filesystem
# as an Android sparse ext4 image, the installer and checksums (docs/IMAGE.md, Stage 2).
#
#   image/make-release.sh
#     env ROOTFS   finished rootfs tree (default build/rootfs, after build-rootfs.sh finish)
#     env BOOT_IMG p20 boot image (default: the current one, v2-AQ, kernel #29)
#     env OUT      output directory (default build/release)
#     env KEEP_RAW 1 keeps the raw ext4 next to the sparse one (for the QEMU test)
#
# The ext4 is built with mkfs.ext4 -d (as image/qemu-boot-test.sh does: no mount, keeps owners,
# modes and xattrs) and sized to its contents plus headroom, not to a partition: owners' userdata
# differs by model, sunstone-grow-root.service grows it on first boot, and fastboot writes only
# the sparse image's data, so the size costs nothing to ship. img2simg makes the sparse image the
# owner's fastboot flashes (split by fastboot itself into kaeru's 128 MiB download size).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${BUILD:-$ROOT/build}"
ROOTFS="${ROOTFS:-$BUILD/rootfs}"
BOOT_IMG="${BOOT_IMG:-$ROOT/linux/dtb-out/boot.img}"
if [[ ! -f $BOOT_IMG && -f "$ROOT/linux/dtb-out/boot-v2-AQ-clkgroups-k29-p20.img" ]]; then
	BOOT_IMG="$ROOT/linux/dtb-out/boot-v2-AQ-clkgroups-k29-p20.img"
fi
OUT="${OUT:-$BUILD/release}"
BOOT_PART_SIZE=$((32 * 1024 * 1024))   # getvar partition-size:boot (docs/lab-log.md, section 14)

die() { echo "make-release: $*" >&2; exit 1; }
log() { echo "==> $*"; }

[[ $OUT == "$BUILD"/* ]] || die "OUT must be under $BUILD (it runs in Docker with $ROOT mounted)"
[[ -f $BOOT_IMG ]] || die "no boot image $BOOT_IMG"
[[ -e $ROOTFS/etc/sunstone-rootfs ]] ||
	die "$ROOTFS has no etc/sunstone-rootfs: the initramfs would not boot it (re-run the overlay phase)"
[[ -e $ROOTFS/etc/pacman.d/gnupg ]] && die "$ROOTFS has a pacman keyring: run build-rootfs.sh finish first"

# The boot image's kernel must have its modules in the rootfs.
kver=$(python3 - "$BOOT_IMG" "$BOOT_PART_SIZE" <<'EOF'
import gzip, re, struct, sys
data = open(sys.argv[1], "rb").read()
if data[:8] != b"ANDROID!":
    sys.exit("not an Android boot image")
if len(data) > int(sys.argv[2]):
    sys.exit(f"{len(data)} bytes: larger than the boot partition")
kernel_size, = struct.unpack_from("<I", data, 8)
page_size, = struct.unpack_from("<I", data, 36)
kernel = data[page_size:page_size + kernel_size]
if kernel[:2] == b"\x1f\x8b":
    kernel = gzip.decompress(kernel)
m = re.search(rb"Linux version (\S+)", kernel)
if not m:
    sys.exit("no 'Linux version' string in the kernel")
print(m.group(1).decode())
EOF
) || die "boot image check failed"
[[ -d $ROOTFS/usr/lib/modules/$kver ]] || die "boot kernel $kver has no modules in $ROOTFS/usr/lib/modules"
log "boot image $(basename "$BOOT_IMG"): kernel $kver, modules present"

rm -rf "$OUT"
mkdir -p "$OUT"
rel=${OUT#"$ROOT"/}
log "building userdata.img from $ROOTFS (mkfs.ext4 -d + img2simg, in Docker)"
docker run --rm -v "$ROOT:/work" -v "$ROOTFS:/rootfs:ro" -e KEEP_RAW="${KEEP_RAW:-0}" debian:trixie \
	bash -euo pipefail -c '
	export DEBIAN_FRONTEND=noninteractive
	apt-get update -qq; apt-get install -y -qq e2fsprogs android-sdk-libsparse-utils >/dev/null
	out=/work/'"$rel"'
	# Contents plus a fifth for metadata (inode tables, journal) and 1 GiB to spare, in whole GiB.
	used=$(du -sx --block-size=1M /rootfs | cut -f1)
	size=$(( (used * 6 / 5 + 1024 + 1023) / 1024 ))
	echo "rootfs ${used} MiB -> ${size} GiB ext4"
	truncate -s "${size}G" "$out/userdata.raw"
	mkfs.ext4 -q -F -L sunstone-root -d /rootfs "$out/userdata.raw"
	e2fsck -fn "$out/userdata.raw"
	img2simg "$out/userdata.raw" "$out/userdata.img"
	[[ $KEEP_RAW == 1 ]] || rm "$out/userdata.raw"
	chown -R '"$(id -u):$(id -g)"' "$out"
'

log "assembling $OUT"
install -m0644 "$BOOT_IMG" "$OUT/boot.img"
install -m0755 "$ROOT/installer/install.sh" "$OUT/install.sh"
install -m0755 "$ROOT/tools/boot-fastboot.sh" "$OUT/boot-fastboot.sh"
cp "$ROOT/installer/README.md" "$OUT/README.md"
{
	echo "built $(date -u +%Y-%m-%dT%H:%MZ) from $(git -C "$ROOT" rev-parse --short HEAD)$(git -C "$ROOT" diff --quiet || echo -dirty)"
	echo "boot.img: $(basename "$BOOT_IMG"), kernel $kver"
	echo "omarchy-arm pin: $(grep -m1 '^commit' "$ROOT/image/omarchy.pin" 2>/dev/null || echo '?')"
} > "$OUT/BUILD-INFO"
( cd "$OUT" && sha256sum boot.img userdata.img > SHA256SUMS )
cat "$OUT/SHA256SUMS"
ls -lh "$OUT"
