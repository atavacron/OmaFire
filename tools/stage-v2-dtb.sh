#!/bin/bash
# stage-v2-dtb.sh - build our board DT into a p20 boot header v2 image, plus the two small
# pieces needed to assemble it on the tablet without pushing 15 MB. Host only; never flashes.
#
#   tools/stage-v2-dtb.sh NAME [KERNEL_IMAGE_GZ [RAMDISK_CPIO_GZ]]
#
# With KERNEL_IMAGE_GZ the kernel is replaced; the image then differs from p20 beyond the DTB,
# so copy the whole image (scp over WiFi) instead of assembling it on the device.
#
# Writes linux/dtb-out/boot-v2-NAME-p20.img, NAME.hdr (page 0) and NAME.dtbpad (the DTB pages).
# Kernel #19, its initramfs and the stage-2 cmdline are fixed, so pages 1..N of every image are
# identical to what p20 already holds; on the device:
#   { cat NAME.hdr; dd if=/dev/mmcblk0p20 bs=4096 skip=1 count=N; cat NAME.dtbpad; } > NAME.img
# then compare sha256 with the printed value before dd to p20.
set -euo pipefail
NAME=${1:?usage: stage-v2-dtb.sh NAME [KERNEL_IMAGE_GZ]}
KERNEL=${2:-}
RAMDISK=${3:-}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=$ROOT/linux/dtb-out
SRC=$OUT/p20-k19-v3-7c029843.img          # kernel #19 + initramfs, boot header v3
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

bash "$ROOT/tools/build-sunstone-dtb.sh" "$TMP" >"$TMP/build.log" 2>&1 || { cat "$TMP/build.log"; exit 1; }
grep -E "^(ok|note|FAIL)|PASS|REFUSED" "$TMP/build.log" || true
IMG=$OUT/boot-v2-$NAME-p20.img
python3 "$ROOT/tools/mk-boot-v2.py" --from "$SRC" --dtb "$TMP/sunstone.dtb" --out "$IMG" \
	--cmdline "$(cat "$OUT/stage2.cmdline")" --dtbo "$ROOT/docs/lab/undo-kit/dtbo.img" \
	${KERNEL:+--kernel "$KERNEL"} ${RAMDISK:+--ramdisk "$RAMDISK"} | tail -1
cp "$TMP/sunstone.dtb" "$OUT/$NAME.dtb"
cp "$TMP/kernel-view.dts" "$OUT/$NAME.kernel-view.dts"

eval "$(python3 - "$IMG" <<'PY'
import struct, sys
b = open(sys.argv[1], 'rb').read()
page = struct.unpack_from('<I', b, 36)[0]
al = lambda x: (x + page - 1) // page * page
k, r = struct.unpack_from('<I', b, 8)[0], struct.unpack_from('<I', b, 16)[0]
off = page + al(k) + al(r)
print(f"PAGE={page} DTBOFF={off} NPAGES={(off - page) // page}")
PY
)"
head -c "$PAGE" "$IMG" >"$OUT/$NAME.hdr"
tail -c +$((DTBOFF + 1)) "$IMG" >"$OUT/$NAME.dtbpad"
[ -n "$KERNEL$RAMDISK" ] && { echo "image  $(sha256sum "$IMG" | cut -c1-64)  $(stat -c%s "$IMG") B  (new kernel: copy the whole image)"; exit 0; }
cmp -s <(head -c "$DTBOFF" "$IMG" | tail -c +$((PAGE + 1))) \
       <(head -c "$DTBOFF" "$OUT/boot-v2H-emmcreg-p20.img" | tail -c +$((PAGE + 1))) \
	|| { echo "kernel/ramdisk pages differ from v2-H: on-device assembly would be wrong" >&2; exit 1; }
echo "image  $(sha256sum "$IMG" | cut -c1-64)  $(stat -c%s "$IMG") B"
echo "hdr    $(sha256sum "$OUT/$NAME.hdr" | cut -c1-16)  dtbpad $(sha256sum "$OUT/$NAME.dtbpad" | cut -c1-16)  pages 1..$NPAGES from p20"
