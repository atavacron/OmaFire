#!/bin/bash
# build-ttfx-aarch64.sh - cross-compile ttfx (Omarchy's terminal text effects, x86_64-only
# upstream) for aarch64 as a static musl binary and package it for Arch Linux ARM.
#   tools/build-ttfx-aarch64.sh [TAG]      (default v0.5.0)
# Needs: rustup targets aarch64-unknown-linux-musl, aarch64-linux-gnu-gcc (linker), makepkg.
# Output: packaging/ttfx/ttfx-<ver>-1-aarch64.pkg.tar.zst
set -euo pipefail
TAG=${1:-v0.5.0}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC=$ROOT/tools/ttfx
[ -d "$SRC/.git" ] || git clone -q https://github.com/omacom/ttfx.git "$SRC"
git -C "$SRC" fetch -q --depth 1 origin tag "$TAG" 2>/dev/null || true
git -C "$SRC" -c advice.detachedHead=false checkout -q "$TAG"
(cd "$SRC" && CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_LINKER=aarch64-linux-gnu-gcc \
	cargo build --release --target aarch64-unknown-linux-musl)
file "$SRC/target/aarch64-unknown-linux-musl/release/ttfx" | grep -q "ARM aarch64.*statically linked"
cd "$ROOT/packaging/ttfx"
sed -i "s/^pkgver=.*/pkgver=${TAG#v}/" PKGBUILD
CARCH=aarch64 makepkg -f --nodeps --noconfirm >/dev/null
ls -l ttfx-*-aarch64.pkg.tar.zst
