#!/bin/bash
# install.sh - install Omarchy on an unlocked Amazon Fire Max 11 ("sunstone") over fastboot, or
# put Fire OS back. Needs only Google's fastboot (Android platform-tools) on this computer.
#
#   ./install.sh                     install (asks before erasing anything)
#   ./install.sh --dry-run           run every check, write nothing to the tablet
#   ./install.sh --restore-fireos [BOOT_BACKUP]
#                                    flash the saved Fire OS boot image back and erase userdata
#   options: --yes (do not ask), --fastboot PATH (else $FASTBOOT, ./platform-tools, then PATH)
#
# Writes only the "boot" and "userdata" partitions; nothing else on the tablet is touched, so
# Fire OS stays restorable. Before the first write it saves the tablet's own boot partition to
# backup/ next to this script; --restore-fireos uses that copy.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
BACKUP_DIR="$HERE/backup"
PRODUCT=sunstone
SPARSE_MAGIC=ed26ff3a

mode=install dry=0 yes=0 restore_img="" FB="${FASTBOOT:-}"
while (($#)); do
	case $1 in
		--dry-run) dry=1 ;;
		--yes) yes=1 ;;
		--restore-fireos)
			mode=restore
			if [[ ${2:-} && $2 != --* ]]; then restore_img=$2; shift; fi ;;
		--fastboot) FB=${2:?--fastboot needs a path}; shift ;;
		-h|--help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
		*) echo "unknown option $1 (see --help)" >&2; exit 2 ;;
	esac
	shift
done

say() { printf '%s\n' "$*"; }
step() { printf '\n== %s\n' "$*"; }
die() { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }

sha256() {
	if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1
	else shasum -a 256 "$1" | cut -d' ' -f1; fi
}
filesize() { wc -c < "$1" | tr -d ' '; }

if [[ -z $FB ]]; then
	if [[ -x $HERE/platform-tools/fastboot ]]; then FB=$HERE/platform-tools/fastboot
	else FB=$(command -v fastboot || true); fi
fi
[[ -n $FB && -x $FB ]] || die "fastboot not found. Install Android platform-tools
  (https://developer.android.com/tools/releases/platform-tools), then put it on PATH, unpack it
  next to this script as platform-tools/, or pass --fastboot PATH."

serial=""
fb() { "$FB" ${serial:+-s "$serial"} "$@"; }
# A write: printed instead of run under --dry-run.
fb_write() {
	if ((dry)); then say "  (dry run) would run: fastboot $*"; return 0; fi
	fb "$@"
}
# "fastboot getvar X" prints "X: value" on stderr. Read all of its output (cutting it off early
# has desynced kaeru's USB before).
getvar() { fb getvar "$1" 2>&1 | awk -v k="$1: " 'index($0, k) == 1 && !v { v = substr($0, length(k) + 1) } END { print v }'; }

confirm() {
	((yes)) && return 0
	if ((dry)); then printf '\n%s\n  (dry run) would ask for "%s"\n' "$1" "$2"; return 0; fi
	local answer
	printf '\n%s\nType "%s" to go on, anything else stops: ' "$1" "$2"
	read -r answer
	[[ $answer == "$2" ]] || die "not confirmed; nothing more was written."
}

wait_for_device() {
	step "Looking for the tablet in fastboot mode"
	local devs i
	for ((i = 0; i < 120; i++)); do
		devs=$("$FB" devices 2>/dev/null | awk '$2 == "fastboot" { print $1 }')
		[[ -n $devs ]] && break
		((i == 0)) && say "  Waiting. With the tablet off, hold Volume Down and press Power (or 'adb reboot bootloader')."
		sleep 1
	done
	[[ -n $devs ]] || die "no device in fastboot mode after 2 minutes."
	(($(wc -l <<<"$devs") == 1)) || die "more than one fastboot device is connected; unplug the others."
	serial=$devs
	say "  found $serial"

	local product unlocked
	product=$(getvar product)
	[[ $product == "$PRODUCT" ]] || die "this device reports product '$product', not '$PRODUCT' (Fire Max 11). Nothing was written."
	unlocked=$(getvar unlocked)
	[[ $unlocked == yes ]] || die "the bootloader is not unlocked (unlocked: '${unlocked:-no answer}'). Unlock it first; nothing was written."
	say "  product $product, bootloader unlocked"
}

part_size() {
	local v
	v=$(getvar "partition-size:$1")
	[[ $v =~ ^0x[0-9a-fA-F]+$ ]] || die "the tablet did not report the size of its '$1' partition ('$v')."
	echo $((v))
}

# Save the partition to FILE; returns non-zero if fastboot cannot read it.
fetch() { fb fetch "$1" "$2" >/dev/null 2>&1 && [[ -s $2 ]]; }
is_boot_image() { [[ $(head -c 8 "$1") == ANDROID! ]]; }
# Does the boot partition read back as IMAGE (the partition is larger; compare IMAGE's length)?
boot_matches() { cmp -s -n "$(filesize "$2")" "$1" "$2"; }

verify_boot() {
	local want=$1 tmp
	((dry)) && return 0
	step "Checking what was written to boot"
	tmp=$(mktemp)
	fetch boot "$tmp" || { rm -f "$tmp"; say "  could not read boot back; skipping this check"; return 0; }
	if boot_matches "$tmp" "$want"; then rm -f "$tmp"; say "  boot matches"
	else rm -f "$tmp"; die "boot does not read back as written. The tablet is still in fastboot; run this again."; fi
}

newest_backup() { ls -1t "$BACKUP_DIR"/boot-"$serial"-*.img 2>/dev/null | head -n 1; }

do_install() {
	local boot=$HERE/boot.img data=$HERE/userdata.img
	step "Checking the release files"
	[[ -f $boot && -f $data && -f $HERE/SHA256SUMS ]] || die "boot.img, userdata.img and SHA256SUMS must be next to this script."
	local name want got
	while read -r want name; do
		[[ $name == boot.img || $name == userdata.img ]] || continue
		got=$(sha256 "$HERE/$name")
		[[ $got == "$want" ]] || die "$name is damaged (checksum differs). Download it again."
		say "  $name checksum OK"
	done < "$HERE/SHA256SUMS"
	is_boot_image "$boot" || die "boot.img is not an Android boot image."
	[[ $(od -An -tx4 -N4 "$data" | tr -d ' ') == "$SPARSE_MAGIC" ]] || die "userdata.img is not a sparse image."
	local blk blocks fs_bytes
	read -r blk blocks < <(od -An -tu4 -j12 -N8 "$data")
	fs_bytes=$((blk * blocks))

	wait_for_device
	local boot_part data_part
	boot_part=$(part_size boot)
	data_part=$(part_size userdata)
	(($(filesize "$boot") <= boot_part)) || die "boot.img is larger than the tablet's boot partition."
	((fs_bytes <= data_part)) || die "the Omarchy filesystem ($fs_bytes bytes) is larger than userdata ($data_part bytes)."
	say "  boot partition $((boot_part >> 20)) MiB, userdata $((data_part >> 30)) GiB: both fit"

	step "Saving the tablet's own boot partition (needed to put Fire OS back)"
	mkdir -p "$BACKUP_DIR"
	local saved="$BACKUP_DIR/boot-$serial-$(date +%Y%m%d-%H%M%S).img"
	if ((dry)); then
		say "  (dry run) would run: fastboot fetch boot $saved"
	else
		fetch boot "$saved.part" || { rm -f "$saved.part"; die "could not read the boot partition (this fastboot may be too old for 'fetch'; platform-tools 34 or newer has it). Nothing was written."; }
		is_boot_image "$saved.part" || { rm -f "$saved.part"; die "the boot partition did not read back as a boot image. Nothing was written."; }
		if boot_matches "$saved.part" "$boot"; then
			rm -f "$saved.part"
			say "  boot already holds this Omarchy boot image (a reinstall)."
			[[ -n $(newest_backup) ]] && say "  Fire OS boot backup from earlier: $(newest_backup)" ||
				say "  WARNING: no Fire OS boot backup for this tablet is in $BACKUP_DIR."
		else
			mv "$saved.part" "$saved"
			say "  saved $saved ($(sha256 "$saved" | cut -c1-16)...) - keep this file"
		fi
	fi

	confirm "This ERASES everything in Fire OS's user data (apps, accounts, files) on $serial and
replaces it with Omarchy. Fire OS itself stays on the tablet; './install.sh --restore-fireos'
puts it back (as after a factory reset)." erase

	step "Writing Omarchy to userdata (several minutes)"
	fb_write flash userdata "$data" ||
		die "writing userdata failed. boot is unchanged, so the tablet still starts Fire OS, which may ask for a factory reset. Run this again."
	step "Writing the Omarchy boot image"
	fb_write flash boot "$boot" ||
		die "writing boot failed after userdata was written. The tablet is still in fastboot; run this again."
	verify_boot "$boot"

	step "Restarting into Omarchy"
	fb_write reboot
	say "
Done. The first start takes a minute or two (it grows the filesystem and sets up the package
keyring). User 'alarm', password 'alarm' (root: 'root'); change both with 'passwd'.
To go back to Fire OS later: ./install.sh --restore-fireos"
}

do_restore() {
	wait_for_device
	step "Finding the Fire OS boot backup"
	local img=${restore_img:-$(newest_backup)}
	[[ -n $img && -f $img ]] || die "no Fire OS boot backup for $serial in $BACKUP_DIR (pass its path: --restore-fireos FILE)."
	is_boot_image "$img" || die "$img is not an Android boot image."
	[[ -f $HERE/boot.img ]] && boot_matches "$img" "$HERE/boot.img" &&
		die "$img is the Omarchy boot image, not Fire OS's."
	(($(filesize "$img") <= $(part_size boot))) || die "$img is larger than the boot partition."
	say "  using $img"

	confirm "This ERASES Omarchy (everything in userdata) on $serial and puts Fire OS's boot image
back. Fire OS then starts as after a factory reset." erase

	step "Writing the Fire OS boot image"
	fb_write flash boot "$img" || die "writing boot failed. The tablet is still in fastboot; run this again."
	verify_boot "$img"
	step "Erasing userdata"
	fb_write erase userdata || die "erasing userdata failed. Fire OS may ask for a factory reset; accept it."
	step "Restarting into Fire OS"
	fb_write reboot
	say "
Done. Fire OS sets itself up as after a factory reset. If it shows a recovery screen asking to
wipe data, choose 'Wipe data/factory reset'."
}

((dry)) && say "Dry run: checks only, nothing is written to the tablet."
case $mode in
	install) do_install ;;
	restore) do_restore ;;
esac
