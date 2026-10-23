#!/bin/bash
# installer/tests/run.sh - exercise install.sh against a fake fastboot (no tablet needed).
# Each case gets a fresh release folder and a fake tablet whose partitions are files.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
INSTALL="$HERE/../install.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
pass=0 fail=0

# fake fastboot: state in $FAKE (product, unlocked, boot, sizes); writes logged to $FAKE/log.
cat > "$WORK/fastboot" <<'EOF'
#!/bin/bash
[[ $1 == -s ]] && shift 2
case $1 in
	devices) [[ -e $FAKE/absent ]] || printf 'FAKESERIAL\tfastboot\n' ;;
	getvar)
		case $2 in
			product) v=$(cat "$FAKE/product") ;;
			unlocked) v=$(cat "$FAKE/unlocked") ;;
			partition-size:boot) v=0x2000000 ;;
			partition-size:userdata) v=$(cat "$FAKE/userdata-size") ;;
		esac
		echo "$2: $v" >&2; echo "Finished. Total time: 0.001s" >&2 ;;
	fetch) [[ -e $FAKE/no-fetch ]] && { echo "unknown command" >&2; exit 1; }
		cp "$FAKE/boot" "$3" ;;
	flash) echo "flash $2" >> "$FAKE/log"
		[[ $2 == boot ]] && { cp "$3" "$FAKE/boot"; truncate -s 32M "$FAKE/boot"; }; true ;;
	erase|reboot) echo "$*" >> "$FAKE/log" ;;
	*) echo "fake fastboot: unexpected $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$WORK/fastboot"

setup() {
	R=$WORK/case$((pass + fail)); FAKE=$R/tablet
	mkdir -p "$R/rel" "$FAKE"
	cp "$INSTALL" "$R/rel/install.sh"
	{ printf 'ANDROID!'; head -c 4096 /dev/urandom; } > "$R/rel/boot.img"
	# sparse header: magic, version 1.0, header sizes, blk_sz 4096, total_blks 3670016 (14 GiB)
	python3 -c 'import struct,sys; sys.stdout.buffer.write(struct.pack("<IHHHHIIII",0xed26ff3a,1,0,28,12,4096,3670016,0,0))' > "$R/rel/userdata.img"
	( cd "$R/rel" && sha256sum boot.img userdata.img > SHA256SUMS )
	{ printf 'ANDROID!'; head -c 1000 /dev/urandom; } > "$FAKE/boot"; truncate -s 32M "$FAKE/boot"
	cp "$FAKE/boot" "$R/stock-boot"
	echo sunstone > "$FAKE/product"; echo yes > "$FAKE/unlocked"
	echo 0xd66e00000 > "$FAKE/userdata-size"   # 53.6 GB
	: > "$FAKE/log"
	export FAKE
}
run() { FASTBOOT=$WORK/fastboot bash "$R/rel/install.sh" "$@" > "$R/out" 2>&1 <<<"${INPUT:-}"; }
check() {
	if eval "$2"; then pass=$((pass + 1)); echo "ok   $1"
	else fail=$((fail + 1)); echo "FAIL $1"; sed 's/^/     /' "$R/out"; echo "     log: $(tr '\n' ';' < "$FAKE/log")"; fi
}

setup; run --dry-run
check "dry run writes nothing" '[[ ! -s $FAKE/log ]] && ! ls "$R/rel/backup"/*.img >/dev/null 2>&1 && grep -q "would run: fastboot flash userdata" "$R/out"'

setup; INPUT=erase run
check "install: backup, userdata then boot, reboot" '[[ $(tr "\n" " " < "$FAKE/log") == "flash userdata flash boot reboot " ]] && cmp -s "$R/stock-boot" "$R"/rel/backup/boot-FAKESERIAL-*.img && cmp -s -n 4104 "$FAKE/boot" "$R/rel/boot.img"'

setup; INPUT=no run || true
check "install: not confirmed, nothing written" '[[ ! -s $FAKE/log ]] && grep -q "not confirmed" "$R/out"'

setup; echo karat > "$FAKE/product"; run --yes || true
check "install: wrong product refused" '[[ ! -s $FAKE/log ]] && grep -q "not .sunstone." "$R/out"'

setup; echo no > "$FAKE/unlocked"; run --yes || true
check "install: locked bootloader refused" '[[ ! -s $FAKE/log ]] && grep -q "not unlocked" "$R/out"'

setup; echo 0x200000000 > "$FAKE/userdata-size"; run --yes || true
check "install: userdata too small refused" '[[ ! -s $FAKE/log ]] && grep -q "larger than userdata" "$R/out"'

setup; printf x >> "$R/rel/userdata.img"; run --yes || true
check "install: damaged file refused" '[[ ! -s $FAKE/log ]] && grep -q "damaged" "$R/out"'

setup; touch "$FAKE/no-fetch"; run --yes || true
check "install: no fetch, no backup, nothing written" '[[ ! -s $FAKE/log ]] && grep -q "could not read the boot partition" "$R/out"'

setup; run --yes; : > "$FAKE/log"; run --yes
check "reinstall: keeps the Fire OS backup, does not save ours" '[[ $(ls "$R"/rel/backup/*.img | wc -l) == 1 ]] && grep -q "a reinstall" "$R/out" && grep -q "flash userdata" "$FAKE/log"'

setup; run --yes; : > "$FAKE/log"; run --restore-fireos --yes
check "restore: stock boot back, userdata erased" '[[ $(tr "\n" " " < "$FAKE/log") == "flash boot erase userdata reboot " ]] && cmp -s "$FAKE/boot" "$R/stock-boot"'

setup; run --restore-fireos --yes || true
check "restore: no backup refused" '[[ ! -s $FAKE/log ]] && grep -q "no Fire OS boot backup" "$R/out"'

setup; run --restore-fireos "$R/rel/boot.img" --yes || true
check "restore: refuses the Omarchy boot image" '[[ ! -s $FAKE/log ]] && grep -q "is the Omarchy boot image" "$R/out"'

echo "$pass passed, $fail failed"
((fail == 0))
