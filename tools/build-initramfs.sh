#!/bin/bash
# build-initramfs.sh - pack linux/initramfs/ (the p20 busybox initramfs) into a gzip cpio.
#   tools/build-initramfs.sh OUT.cpio.gz
# Deterministic: sorted entries, no gzip name/timestamp, mtimes clamped to the newest file.
#
# Refuses to pack a tree that cannot boot or that has lost its fixes. The binaries are
# gitignored (linux/mkrootfs.sh initramfs regenerates them), so a fresh clone has /init and no
# busybox: the kernel then panics with "No working init found" and panic=10 boot-loops, and
# nothing downstream (mk-boot-v2.py checks only the gzip magic) would notice.
set -euo pipefail
OUT=$(realpath -m "${1:?usage: build-initramfs.sh OUT.cpio.gz}")
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC="$ROOT/linux/initramfs"

die() { echo "build-initramfs: $*" >&2; exit 1; }
# aarch64 ELF: "\x7fELF", then e_machine (offset 18, little-endian) 0xb7.
is_a64() { [[ $(od -An -tx1 -j0 -N4 "$1" | tr -d ' ') == 7f454c46 &&
              $(od -An -tx1 -j18 -N2 "$1" | tr -d ' ') == b700 ]]; }

[[ -f $SRC/init ]] || die "no init"
[[ $(head -c 14 "$SRC/init") == '#!/bin/busybox' ]] || die "init does not start with #!/bin/busybox"
# The rootfs mount must keep nodelalloc (p26 SEEK_DATA data loss; see init, mount_root).
grep -q 'ROOT_FLAGS="${SUNSTONE_ROOT_FLAGS-nodelalloc}"' "$SRC/init" || die "init lost nodelalloc"
[[ -f $SRC/bin/busybox ]] && is_a64 "$SRC/bin/busybox" ||
	die "bin/busybox missing or not aarch64; run linux/mkrootfs.sh initramfs"
for t in e2fsck debugfs tune2fs; do
	[[ -f $SRC/sbin/$t ]] || die "sbin/$t missing; run linux/mkrootfs.sh initramfs"
done
[[ -f $SRC/lib/ld-linux-aarch64.so.1 ]] || die "lib/ld-linux-aarch64.so.1 missing"
if command -v readelf >/dev/null; then
	for n in $(readelf -d "$SRC"/sbin/* "$SRC"/usr/lib/*.so* 2>/dev/null |
	           sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | sort -u); do
		[[ -e $SRC/usr/lib/$n || -e $SRC/lib/$n ]] || die "library $n missing for sbin/"
	done
fi
[[ -f $SRC/etc/e2fsck.conf ]] || die "etc/e2fsck.conf missing"

# Pack a copy so modes and mtimes can be normalised without touching the tree.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -a "$SRC/." "$STAGE/"
# The provenance manifests are for provisioning, not for the booted initramfs.
rm -f "$STAGE/PROVENANCE.toml" "$STAGE/firmware.sha256"
chmod 0755 "$STAGE/init" "$STAGE/bin/busybox" "$STAGE"/sbin/*  # an agent umask writes 0600
# Timestamp: SOURCE_DATE_EPOCH, else the HEAD commit time (deterministic across
# clones of the same commit), else the newest mtime in the tree.
EPOCH=${SOURCE_DATE_EPOCH:-$(git -C "$ROOT" log -1 --format=%ct 2>/dev/null || true)}
EPOCH=${EPOCH:-$(find "$SRC" -mindepth 1 -printf '%T@\n' | sort -n | tail -n1 | cut -d. -f1)}
find "$STAGE" -mindepth 1 -exec touch -h -d "@$EPOCH" {} +
cd "$STAGE"
find . -mindepth 1 -printf '%P\n' | LC_ALL=C sort | cpio -o -H newc --reproducible -R 0:0 --quiet | gzip -9n >"$OUT"
echo "$OUT $(stat -c%s "$OUT") B $(sha256sum "$OUT" | cut -c1-16)"
