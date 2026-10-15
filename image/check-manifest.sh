#!/bin/bash
# Verify every package in image/packages.txt still resolves against today's Arch Linux ARM
# aarch64 repositories (core/extra/alarm/aur). Catches the "package dropped from the mirror or
# renamed" problem before a rootfs build wastes an hour. No root, no chroot: it just downloads the
# repo databases and checks names, provides and groups. Part of the shareable image (docs/IMAGE.md).
#
#   image/check-manifest.sh
#
# Env: MIRROR (ALARM mirror base, default mirror.archlinuxarm.org), CACHE (db cache dir).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="$ROOT/image/packages.txt"
MIRROR="${MIRROR:-http://mirror.archlinuxarm.org/aarch64}"
CACHE="${CACHE:-${TMPDIR:-/tmp}/sunstone-dbcheck}"
REPOS=(core extra alarm aur)

mkdir -p "$CACHE"
names="$CACHE/known.txt"; : > "$names"

for r in "${REPOS[@]}"; do
	db="$CACHE/$r.db"
	if [[ ! -s "$db" ]]; then
		echo "fetching $r.db ..." >&2
		curl -fsSL --retry 3 -o "$db" "$MIRROR/$r/$r.db" || { echo "  (could not fetch $r)" >&2; continue; }
	fi
	# Each desc file has %NAME% / %PROVIDES% / %GROUPS% stanzas; collect all three as resolvable.
	bsdtar -xOf "$db" '*/desc' 2>/dev/null | awk '
		/^%NAME%$/     {want=1; next}
		/^%PROVIDES%$/ {want=1; next}
		/^%GROUPS%$/   {want=1; next}
		/^%/           {want=0; next}
		want && NF     {sub(/[<>=].*/,""); print}
	' >> "$names"
done

sort -u "$names" -o "$names"
echo "known resolvable names: $(wc -l < "$names")"

missing=0
while read -r pkg; do
	grep -qxF "$pkg" "$names" || { echo "MISSING: $pkg"; missing=$((missing+1)); }
done < <(grep -vE '^#|^$' "$MANIFEST")

total=$(grep -cvE '^#|^$' "$MANIFEST")
echo "----"
if [[ $missing -eq 0 ]]; then
	echo "OK: all $total manifest packages resolve against ${REPOS[*]}"
else
	echo "FAIL: $missing of $total manifest packages do not resolve"
	exit 1
fi
