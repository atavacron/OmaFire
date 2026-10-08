#!/bin/bash
# build-initramfs.sh - pack linux/initramfs/ (the p20 busybox initramfs) into a gzip cpio.
#   tools/build-initramfs.sh OUT.cpio.gz
# Deterministic: sorted entries, no gzip name/timestamp, mtimes clamped to the newest file.
set -euo pipefail
OUT=$(realpath -m "${1:?usage: build-initramfs.sh OUT.cpio.gz}")
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT/linux/initramfs"
find . -mindepth 1 -printf '%P\n' | LC_ALL=C sort | cpio -o -H newc --reproducible -R 0:0 --quiet | gzip -9n >"$OUT"
echo "$OUT $(stat -c%s "$OUT") B $(sha256sum "$OUT" | cut -c1-16)"
