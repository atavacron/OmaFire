#!/usr/bin/env bash
# p26 (our Linux rootfs) health work, from TWRP over adb.
#
# Why TWRP: e2fsck on a mounted filesystem is unsupported, and p26 is *the* rootfs of the running
# system. TWRP gives us a root shell with the partition unmounted, and adb gives us a real USB link
# (the running system's gadget is serial-only, so nothing can be pulled from it).
#
#   bash docs/lab/twrp-fsck-p26.sh --state      # superblock + mount state (safe, default)
#   bash docs/lab/twrp-fsck-p26.sh --image      # stream p26 to the host, compressed  <- safety net
#   bash docs/lab/twrp-fsck-p26.sh --dry-run    # e2fsck -fn: what it WOULD fix; changes nothing
#   bash docs/lab/twrp-fsck-p26.sh --prove-copy # host-side: repair the COPY, prove it mounts
#   bash docs/lab/twrp-fsck-p26.sh --repair     # e2fsck -fy on the device, then re-check
#
# The order that makes this safe rather than hopeful:
#   1. --image        (nothing is touched; we can always go back)
#   2. --dry-run      (see the damage before agreeing to change anything)
#   3. --prove-copy   (run the repair on the copy, confirm it ends clean and mounts read-only)
#   4. --repair       (apply the same thing to the device)
set -uo pipefail
R=.
ADB=$R/tools/platform-tools/adb
PART=${PART:-/dev/block/mmcblk0p26}
IMG=${IMG:-$R/docs/lab/undo-kit/p26-pre-fsck.img.gz}
WORK=${WORK:-$R/docs/lab/undo-kit/p26-fsck-work}
MODE=${1:---state}

s() { echo "== $*"; }
adbsh() { "$ADB" shell "$1" 2>&1; }

need() {
	local d
	d=$("$ADB" devices | awk 'NR>1 && $2=="recovery" {print $1}')
	[ -n "$d" ] || { echo "!! no adb device in 'recovery' — boot TWRP first (Vol-Down + Power)"; exit 2; }
	echo "   device: $d"
}

umount_data() {   # TWRP auto-mounts p26 at /data; e2fsck needs it gone
	if adbsh "mount | grep -q '$PART'"; then
		s "unmounting /data (TWRP has p26 mounted there)"
		adbsh "umount /data" >/dev/null
		sleep 1
		if adbsh "mount | grep -q '$PART'"; then
			echo "!! $PART is still mounted — refusing to run e2fsck on a mounted filesystem"
			adbsh "mount | grep '$PART'"
			exit 3
		fi
	fi
	s "p26 is not mounted (safe to check)"
}

case "$MODE" in
--state)
	need
	s "partition + mount state"
	adbsh "ls -l $PART; mount | grep '$PART' || echo '   (not mounted)'"
	s "superblock — the before record"
	adbsh "tune2fs -l $PART 2>&1 | head -32"
	;;

--image)
	need; umount_data
	mkdir -p "$(dirname "$IMG")"
	s "streaming $PART -> $IMG  (53.6 GiB through adb; expect ~20-40 min)"
	# exec-out keeps the byte stream binary-clean; gzip -1 because adb is the bottleneck, not the CPU
	"$ADB" exec-out "dd if=$PART bs=8M 2>/dev/null" | gzip -1 > "$IMG"
	rc=$?
	s "archive"
	ls -l "$IMG"
	if gzip -t "$IMG" 2>/dev/null; then echo "   gzip -t OK — archive is intact"; else echo "!! gzip -t FAILED — do not trust this image"; exit 1; fi
	echo "   to go back:  gzip -dc '$IMG' | adb shell 'dd of=$PART bs=8M'"
	exit $rc
	;;

--dry-run)
	need; umount_data
	s "e2fsck -fn (read-only: reports what it would fix, changes nothing)"
	adbsh "e2fsck -fn $PART 2>&1 | tail -40"
	;;

--prove-copy)
	[ -f "$IMG" ] || { echo "!! no image at $IMG — run --image first"; exit 2; }
	mkdir -p "$WORK"
	COPY=$WORK/p26.img
	if [ ! -f "$COPY" ]; then
		s "expanding the image to a sparse file at $COPY (conv=sparse: mostly holes)"
		gzip -dc "$IMG" | dd of="$COPY" bs=8M conv=sparse status=none
	fi
	du -h --apparent-size "$COPY" | sed 's/^/   apparent: /'
	du -h "$COPY" | sed 's/^/   on disk:  /'
	# debugfs needs no privileges and works on a plain file, so the "did the repair keep the tree"
	# question is answerable without root (the loop mount below is the only part that wants root).
	have_debugfs=0
	command -v debugfs >/dev/null && have_debugfs=1
	counts() {
		local img=$1 d
		for d in / /etc /usr/bin /usr/lib/systemd /usr/share; do
			printf "   %-20s %s entries\n" "$d" "$(debugfs -R "ls $d" "$img" 2>/dev/null | wc -l)"
		done
	}
	if [ "$have_debugfs" = 1 ]; then
		s "tree BEFORE repair (entry counts, from the copy)"
		counts "$COPY" | tee "$WORK/counts.pre"
	fi
	s "the damage, as e2fsck sees it on the COPY (compare against the device dry run)"
	e2fsck -fn "$COPY" 2>&1 | tail -40
	s "repairing the COPY (not the device)"
	e2fsck -fy "$COPY" 2>&1 | tail -25
	s "re-checking the COPY"
	e2fsck -fn "$COPY" 2>&1 | tail -5
	if [ "$have_debugfs" = 1 ]; then
		s "tree AFTER repair"
		counts "$COPY" | tee "$WORK/counts.post"
		if diff -q "$WORK/counts.pre" "$WORK/counts.post" >/dev/null; then
			echo "   IDENTICAL entry counts before/after — the repair removed no files"
		else
			echo "!! entry counts CHANGED:"; diff "$WORK/counts.pre" "$WORK/counts.post"
		fi
		s "the directory the kernel complained about (inode 3057306)"
		debugfs -R "stat <3057306>" "$COPY" 2>&1 | head -12
	fi
	if [ "$(id -u)" = 0 ]; then
		s "read-only mount test"
		M=$WORK/mnt; mkdir -p "$M"
		if mount -o loop,ro "$COPY" "$M" 2>&1; then
			echo "   mounted OK — top level:"; ls "$M" | head -12
			echo "   files visible: $(find "$M" -xdev 2>/dev/null | wc -l)"
			umount "$M" && echo "   unmounted"
		else
			echo "!! the repaired copy will not mount — do NOT run --repair on the device yet"
		fi
	else
		echo "   (read-only mount test skipped: not root — the debugfs checks above stand in for it)"
	fi
	;;

--repair)
	need; umount_data
	s "e2fsck -fy on the DEVICE"
	adbsh "e2fsck -fy $PART 2>&1 | tail -40"
	s "re-check the DEVICE"
	adbsh "e2fsck -fn $PART 2>&1 | tail -6"
	s "superblock after"
	adbsh "tune2fs -l $PART 2>&1 | grep -iE 'state|error count|last checked'"
	;;

*)
	sed -n '2,20p' "$0"
	exit 1
	;;
esac
