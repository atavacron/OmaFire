#!/bin/bash
# deploy-v2-p20.sh - write a staged v2 image (tools/stage-v2-dtb.sh NAME) to p20 over the ACM
# console, pushing only the header page and the DTB pages (~86 KB) and taking the kernel and
# initramfs pages from what p20 already holds.
#
#   docs/lab/deploy-v2-p20.sh NAME            # assemble in /tmp on the device and verify only
#   docs/lab/deploy-v2-p20.sh NAME --write    # ... then dd to p20 and read back
#
# p20 writes need operator approval (docs/CHECKPOINT.md guardrails). The sha256 of the
# assembled image is checked against the host image before anything is written, and the
# written bytes are read back. Rollback image on the device: /root/lab/boot-v2C.img.
set -euo pipefail
NAME=${1:?usage: deploy-v2-p20.sh NAME [--write]}
WRITE=${2:-}
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
OUT=$ROOT/linux/dtb-out
IMG=$OUT/boot-v2-$NAME-p20.img
[ -f "$IMG" ] && [ -f "$OUT/$NAME.hdr" ] && [ -f "$OUT/$NAME.dtbpad" ] || { echo "stage $NAME first" >&2; exit 1; }
SHA=$(sha256sum "$IMG" | cut -c1-64); SIZE=$(stat -c%s "$IMG")
NP=$(( (SIZE - $(stat -c%s "$OUT/$NAME.hdr") - $(stat -c%s "$OUT/$NAME.dtbpad")) / 4096 ))
export ACM_DEV=${ACM_DEV:-/dev/ttyACM0}
bash "$ROOT/docs/lab/push-fast.sh" "$OUT/$NAME.hdr" "/tmp/$NAME.hdr" | tail -1
bash "$ROOT/docs/lab/push-fast.sh" "$OUT/$NAME.dtbpad" "/tmp/$NAME.dtbpad" | tail -1
R=$(bash "$ROOT/docs/lab/rsh.sh" --long 30 "{ cat /tmp/$NAME.hdr; dd if=/dev/mmcblk0p20 bs=4096 skip=1 count=$NP 2>/dev/null; cat /tmp/$NAME.dtbpad; } > /tmp/$NAME.img; sha256sum /tmp/$NAME.img")
echo "$R" | grep -q "$SHA" || { echo "assembled image does not match $SHA:"; echo "$R"; exit 1; }
echo "assembled /tmp/$NAME.img matches $SHA"
[ "$WRITE" = "--write" ] || { echo "verify only; rerun with --write to flash p20"; exit 0; }
R=$(bash "$ROOT/docs/lab/rsh.sh" --long 40 "dd if=/tmp/$NAME.img of=/dev/mmcblk0p20 bs=4096 conv=fsync 2>/dev/null; sync; echo 3 > /proc/sys/vm/drop_caches; head -c $SIZE /dev/mmcblk0p20 | sha256sum")
echo "$R" | grep -q "$SHA" && echo "p20 = $NAME, readback $SHA" || { echo "READBACK MISMATCH:"; echo "$R"; exit 1; }
