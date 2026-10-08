#!/bin/bash
# grok-install.sh - install the Grok CLI's native linux-arm64 binary for user alarm, without
# node or mise. Run as root; the npm package ships bin/grok.br (brotli) that postinstall unpacks.
set -euo pipefail
VER=1.0.41
URL=https://registry.npmjs.org/@xai-official/grok-linux-arm64/-/grok-linux-arm64-$VER.tgz
SHA512_B64='6g8fHFwKb/jdo3XTGXMiA5FrzzUi6q5nKtT3+eXNbNKGtMOmN4t7NNh+IK3S6FlWcG+slL1Po2YDaNgMZ6swqg=='
BIN_SHA256=7c0b8c973af6a78e2037f19ed93033471b8c5e722f9ff04b86b092e066e60d74
DEST=/home/alarm/.local/bin/grok
W=$(mktemp -d /tmp/grok.XXXX)
trap 'rm -rf "$W"' EXIT

curl -fsSL --retry 3 "$URL" -o "$W/pkg.tgz"
got=$(openssl dgst -sha512 -binary "$W/pkg.tgz" | base64 -w0)
[ "$got" = "$SHA512_B64" ] || { echo "FATAL: tarball sha512 mismatch"; exit 1; }
tar xzf "$W/pkg.tgz" -C "$W" package/bin/grok.br
brotli -d -f "$W/package/bin/grok.br" -o "$W/grok"
echo "$BIN_SHA256  $W/grok" | sha256sum -c --quiet || { echo "FATAL: binary sha256 mismatch"; exit 1; }

if [ -f "$DEST" ] && [ "$(stat -c %s "$DEST")" -lt 4096 ]; then
	cp -n "$DEST" /root/lab/grok.mise-stub
fi
install -o alarm -g alarm -m 755 "$W/grok" "$DEST.new"
mv -f "$DEST.new" "$DEST"
sync
echo "installed $DEST ($VER)"
su -l alarm -c "$DEST --version" 2>&1 | head -3
