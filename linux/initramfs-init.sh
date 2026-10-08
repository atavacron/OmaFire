#!/bin/busybox sh
#
# sunstone initramfs — boot from an eMMC partition instead of RAM.
#
# WHY: MediaTek LK forces root=/dev/ram, so this initramfs is the rootfs unless we
# hand off ourselves. To run a real userspace (Arch/Omarchy) we must mount a partition
# and switch_root into it from here.
#
# ORDER MATTERS: the USB ACM console is brought up FIRST. If no rootfs is found we fall
# through to a busybox shell on the same console, so a bad/missing rootfs can never make
# the device unreachable. Never move the console setup below the handoff.
#
# ONE SHELL ONLY (2026-09-10): this init used to spawn a getty shell AND then, on the
# no-handoff path, exec a second `cttyhack sh`. Two shells reading the same tty split
# your typing between them character-by-character ("df" arrives as "d" + "f" in
# different shells) and every command fails with "not found". Exactly one console is
# established below; on the fallback path pid1 just holds instead of exec'ing another.
#
# Installed as /init by linux/mkrootfs.sh (install -m 0755 from this exact file).

BB=/bin/busybox
ROOT_MARKER="etc/sunstone-rootfs"

# Where the real rootfs may live, in priority order. $SUNSTONE_ROOT_PART wins if the
# kernel/cmdline provided it; then p26 (userdata — the real Omarchy target, 53.6 GB),
# then p24 (cache — the 540 MB pilot). Every candidate is validated by its marker file,
# so pointing this at the wrong partition is harmless.
ROOT_CANDIDATES="${SUNSTONE_ROOT_PART:-} /dev/mmcblk0p26 /dev/mmcblk0p24"

# How long to wait for the eMMC to publish a candidate. The mainline MMC stack probes
# asynchronously; on kernel A these appear a second or two after init starts, but a
# single check RACES the probe and silently drops to the rescue shell even though the
# rootfs is perfectly good (observed 2026-09-10). GENEROUS on purpose — the console is
# already live below, so waiting costs nothing and a false "not present" costs a whole
# debug cycle.
PART_WAIT="${SUNSTONE_PART_WAIT:-45}"
MOUNT_TRIES=5

# Everything the host needs to see must reach the USB ACM too: pid1's stdout goes to
# tty0 (the panel), which is why the USB console looked silent on 2026-09-10.
say() {
	echo "$*"
	[ -c /dev/ttyGS0 ] && echo "$*" > /dev/ttyGS0 2>/dev/null
	return 0
}

$BB mkdir -p /proc /sys /dev /tmp /sys/kernel/config /newroot
$BB mount -t proc proc /proc
$BB mount -t sysfs sysfs /sys
$BB mount -t devtmpfs devtmpfs /dev 2>/dev/null || $BB mdev -s
$BB mount -t configfs configfs /sys/kernel/config 2>/dev/null || true

# ---- Type-C ACM console, if mtu3 registered a UDC (ssusb0 peripheral) ----
CONSOLE=0
G=/sys/kernel/config/usb_gadget/g1
UDC=$($BB ls /sys/class/udc 2>/dev/null | $BB head -n1)
if [ -n "$UDC" ] && [ -d /sys/kernel/config/usb_gadget ]; then
	$BB mkdir -p "$G/strings/0x409" "$G/functions/acm.usb0" \
		"$G/configs/c.1/strings/0x409"
	echo 0x1d6b > "$G/idVendor"
	echo 0x0104 > "$G/idProduct"
	echo sunstone > "$G/strings/0x409/serialnumber"
	echo amazon > "$G/strings/0x409/manufacturer"
	echo sunstone-gadget > "$G/strings/0x409/product"
	echo ACM > "$G/configs/c.1/strings/0x409/configuration"
	$BB ln -s "$G/functions/acm.usb0" "$G/configs/c.1/" 2>/dev/null || true
	echo "$UDC" > "$G/UDC"
	$BB setsid $BB getty -n -l /bin/sh 115200 /dev/ttyGS0 &
	CONSOLE=1
	echo "usb gadget acm on $UDC"
fi

# ---- find the rootfs -------------------------------------------------------------
# Wait (bounded) until at least one candidate block device exists.
wait_any_part() {
	i=0
	while [ "$i" -lt "$PART_WAIT" ]; do
		for c in $ROOT_CANDIDATES; do
			[ -b "$c" ] && return 0
		done
		$BB sleep 1
		i=$((i + 1))
	done
	say "sunstone: no candidate partition after ${i}s"
	return 1
}

# Pick the first candidate that mounts and carries $ROOT_MARKER. The probe is
# deliberately NON-DESTRUCTIVE: '-o ro,noload' means ext4 neither replays the journal
# nor writes the superblock, so probing a partition that turns out to belong to
# something else (Fire OS /data is metadata-encrypted) cannot damage it.
find_root() {
	for c in $ROOT_CANDIDATES; do
		[ -b "$c" ] || { say "sunstone: $c not present"; continue; }
		if $BB mount -t ext4 -o ro,noload "$c" /newroot 2>/dev/null; then
			if [ -e "/newroot/$ROOT_MARKER" ]; then
				$BB umount /newroot
				ROOT_PART="$c"
				say "sunstone: rootfs found on $c"
				return 0
			fi
			$BB umount /newroot
			say "sunstone: $c has no $ROOT_MARKER (not a sunstone rootfs)"
		else
			say "sunstone: $c does not mount as ext4"
		fi
	done
	return 1
}

# Mount the chosen partition read-write (find_root only proved it read-only).
mount_root() {
	t=0
	while [ "$t" -lt "$MOUNT_TRIES" ]; do
		if $BB mount -t ext4 "$ROOT_PART" /newroot 2>/dev/null; then
			return 0
		fi
		$BB sleep 1
		t=$((t + 1))
	done
	say "sunstone: cannot mount $ROOT_PART rw after $t tries"
	return 1
}

# Give /dev/ttyGS0 to exactly one reader: the new init's getty. Our own console shell
# still holds the tty and would race the new getty for every keystroke (two readers on
# one tty split input character-by-character — "df" arrives as "d" here and "f" there).
# Kill by fd, never by name: busybox getty exec()s into /bin/sh so the process is
# called "sh", which is why the rootfs side's `killall getty` silently did nothing.
# pid 1 (us) and this shell are spared; fd 0 of pid 1 is /dev/console, not ttyGS0.
console_release() {
	for p in /proc/[0-9]*; do
		pid=${p##*/}
		[ "$pid" = "1" ] && continue
		[ "$pid" = "$$" ] && continue
		tgt=$($BB readlink "$p/fd/0" 2>/dev/null)
		[ "$tgt" = "/dev/ttyGS0" ] && $BB kill -9 "$pid" 2>/dev/null
	done
	return 0
}

handoff() {
	say "sunstone: found rootfs on $ROOT_PART"
	[ -r "/newroot/$ROOT_MARKER" ] && say "$($BB head -n1 "/newroot/$ROOT_MARKER" 2>/dev/null)"
	say "sunstone: handing off — switch_root /newroot /sbin/init"
	console_release
	# pid 1 must hand over; switch_root moves /proc /sys /dev itself and the new init
	# remounts them, so no explicit mount --move here (double-moving the same mount
	# points is a needless failure mode).
	exec $BB switch_root /newroot /sbin/init
	# Only reached if the exec failed — restore a console so the device is not lost.
	say "sunstone: switch_root FAILED, staying in initramfs"
	$BB setsid $BB getty -n -l /bin/sh 115200 /dev/ttyGS0 &
	return 1
}

if wait_any_part && find_root && mount_root; then
	handoff
	say "sunstone: staying in initramfs"
	$BB umount /newroot 2>/dev/null || true
fi

say
say "sunstone initramfs — console shell (no rootfs handoff)"
say "provision/repair: /bin/sunstone-provision-p24"
say
if [ "$CONSOLE" = "1" ]; then
	# The ttyGS0 getty above is the one and only console. Do NOT exec a second
	# shell here — two readers on one tty is what broke every command.
	while true; do $BB sleep 3600; done
else
	exec $BB setsid $BB cttyhack $BB sh
fi
