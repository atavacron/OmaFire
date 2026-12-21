#!/bin/bash
# build-ttfx-aarch64.sh - cross-compile ttfx (Omarchy's terminal text effects, x86_64-only
# upstream) for aarch64 as a static musl binary and place it in vendor/ttfx/.
#   tools/build-ttfx-aarch64.sh [TAG]      (default v0.5.0)
# Needs: rustup targets aarch64-unknown-linux-musl, aarch64-linux-gnu-gcc (linker).
# Output: vendor/ttfx/ttfx-<ver>-aarch64-musl (+ LICENSE, NOTICE). After rebuilding, update
# the sha256sums in packaging/ttfx/PKGBUILD.
set -euo pipefail
TAG=${1:-v0.5.0}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC=$ROOT/tools/ttfx
[ -d "$SRC/.git" ] || git clone -q https://github.com/omacom/ttfx.git "$SRC"
git -C "$SRC" fetch -q --depth 1 origin tag "$TAG" 2>/dev/null || true
git -C "$SRC" -c advice.detachedHead=false checkout -q "$TAG"
(cd "$SRC" && CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_LINKER=aarch64-linux-gnu-gcc \
	RUSTFLAGS="--remap-path-prefix=$HOME=/build --remap-path-prefix=$HOME/.cargo=/build/cargo" \
	cargo build --release --target aarch64-unknown-linux-musl)
file "$SRC/target/aarch64-unknown-linux-musl/release/ttfx" | grep -q "ARM aarch64.*statically linked"
mkdir -p "$ROOT/vendor/ttfx"
cp "$SRC/target/aarch64-unknown-linux-musl/release/ttfx" "$ROOT/vendor/ttfx/ttfx-${TAG#v}-aarch64-musl"
cp "$SRC/LICENSE" "$SRC/NOTICE" "$ROOT/vendor/ttfx/"
sha256sum "$ROOT/vendor/ttfx/ttfx-${TAG#v}-aarch64-musl" "$ROOT/vendor/ttfx/LICENSE" "$ROOT/vendor/ttfx/NOTICE"
