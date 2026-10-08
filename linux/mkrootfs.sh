#!/bin/bash
# Host-only aarch64 *console* rootfs. Never talks to the tablet.
# Base: Arch Linux ARM (same family as unofficial omarchy-arm overlay).
# Do not run omarchy-arm/install.sh here — that is Hyprland, after console.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LINUX="$ROOT/linux"
ROOTFS="$LINUX/rootfs"
INITRAMFS="$LINUX/initramfs"
DL="$LINUX/dl"
FW="$ROOT/docs/lab/firmware"
ALARM_TAR="$DL/ArchLinuxARM-aarch64-latest.tar.gz"
ALARM_URL="${ALARM_URL:-http://ca.us.mirror.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz}"
BUSYBOX_DEB_URL="${BUSYBOX_DEB_URL:-https://deb.debian.org/debian/pool/main/b/busybox/busybox-static_1.38.0-3+b1_arm64.deb}"

mkdir -p "$DL" "$ROOTFS" "$INITRAMFS"

if [[ ${1:-} == initramfs ]]; then
    echo "==> initramfs only (skip ALARM rootfs)"
else
echo "==> Arch Linux ARM aarch64 rootfs"
if [[ ! -s "$ALARM_TAR" ]]; then
    curl -fL --retry 3 -o "$ALARM_TAR.part" "$ALARM_URL"
    mv "$ALARM_TAR.part" "$ALARM_TAR"
fi
ls -lh "$ALARM_TAR"

if [[ ! -x "$ROOTFS/usr/bin/pacman" ]]; then
    echo "==> extract tarball as root in Docker (ALARM dirs are 555; user tar fails)"
    docker run --rm \
        -v "$DL:/dl:ro" \
        -v "$LINUX:/work" \
        debian:trixie \
        bash -c '
            set -euo pipefail
            rm -rf /work/rootfs
            mkdir -p /work/rootfs
            tar --delay-directory-restore -xpf /dl/ArchLinuxARM-aarch64-latest.tar.gz -C /work/rootfs
            chown -R '"$(id -u):$(id -g)"' /work/rootfs
        '
fi

echo "==> console config (no chroot, no qemu)"
install -d -m 0755 \
    "$ROOTFS/etc/systemd/system/getty.target.wants" \
    "$ROOTFS/etc/systemd/system/serial-getty@ttyS0.service.d" \
    "$ROOTFS/etc/systemd/system/serial-getty@console.service.d" \
    "$ROOTFS/etc/systemd/system/serial-getty@ttyGS0.service.d" \
    "$ROOTFS/usr/lib/firmware"

printf 'sunstone\n' > "$ROOTFS/etc/hostname"
cat > "$ROOTFS/etc/hosts" <<'EOF'
127.0.0.1	localhost
127.0.1.1	sunstone
::1		localhost ip6-localhost ip6-loopback
EOF

cat > "$ROOTFS/etc/issue" <<'EOF'
Fire Max 11 sunstone console
Arch Linux ARM aarch64 — host-built, not flashed
Omarchy overlay later (omarchy-arm install.sh). Console first.
EOF

# ALARM defaults: root/root and alarm/alarm. Keep them. Autologin root on serial.
UNIT_SRC="/usr/lib/systemd/system/serial-getty@.service"
if [[ ! -e "$ROOTFS$UNIT_SRC" ]]; then
    UNIT_SRC="/lib/systemd/system/serial-getty@.service"
fi
for tty in ttyS0 console ttyGS0; do
    ln -sfn "$UNIT_SRC" \
        "$ROOTFS/etc/systemd/system/getty.target.wants/serial-getty@${tty}.service"
    cat > "$ROOTFS/etc/systemd/system/serial-getty@${tty}.service.d/autologin.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin root --keep-baud 115200,57600,38400,9600 - %I $TERM
EOF
done

if [[ -d "$FW" ]]; then
    echo "==> vendor firmware -> /usr/lib/firmware (and /lib/firmware if distinct)"
    rsync -a --exclude README.md "$FW/" "$ROOTFS/usr/lib/firmware/"
    if [[ -d "$ROOTFS/lib" && ! -L "$ROOTFS/lib" ]]; then
        mkdir -p "$ROOTFS/lib/firmware"
        rsync -a --exclude README.md "$FW/" "$ROOTFS/lib/firmware/"
    fi
fi
fi

echo "==> tiny busybox initramfs (RAM-boot later; kaeru ramdisk window is 64MiB)"
# Static aarch64 busybox only for the ramdisk. Rootfs stays Arch Linux ARM.
if [[ ! -x "$DL/busybox" ]]; then
    curl -fL --retry 3 -o "$DL/busybox-static.deb" "$BUSYBOX_DEB_URL"
    mkdir -p "$DL/busybox-deb"
    dpkg-deb -x "$DL/busybox-static.deb" "$DL/busybox-deb"
    cp -a "$DL/busybox-deb/usr/bin/busybox" "$DL/busybox"
    chmod 0755 "$DL/busybox"
fi
rm -rf "$INITRAMFS"
mkdir -p "$INITRAMFS"/{bin,dev,proc,sys,tmp,lib/firmware}
cp -a "$DL/busybox" "$INITRAMFS/bin/busybox"
for applet in sh ash mount umount mkdir mdev setsid cttyhack echo cat ls ln \
    sleep getty hostname dmesg reboot poweroff switch_root mknod chmod; do
    ln -sf busybox "$INITRAMFS/bin/$applet"
done
# Canonical init lives OUTSIDE this tree (as linux/initramfs-init.sh) because the
# next line wipes $INITRAMFS. This used to fall back to a stale inline heredoc when the
# file was missing or non-executable, which silently shipped an initramfs missing every
# fix (an agent umask writes files mode 600, so [[ -x ]] is false and the fallback wins).
# Refuse to build instead: a payload that boots but does the wrong thing costs a whole
# device debug cycle, and the difference is invisible in the artifact.
[[ -x "$LINUX/initramfs-init.sh" ]] || {
    echo "FATAL: $LINUX/initramfs-init.sh is missing or not executable." >&2
    echo "       chmod +x it; refusing to build an initramfs with a stale init." >&2
    exit 1
}
install -m 0755 "$LINUX/initramfs-init.sh" "$INITRAMFS/init"
chmod 0755 "$INITRAMFS/init"
if [[ -d "$FW" ]]; then
    for f in \
        novatek_ts_fw_hid_inx.bin \
        WIFI_RAM_CODE_MT7902_1.bin \
        WIFI_MT7902_patch_mcu_1_1_hdr.bin \
        BT_RAM_CODE_MT7902_1_1_hdr.bin \
        EEPROM_MT7902_1.bin \
        WMT_SOC.cfg \
        wifi.cfg \
        bt_mt7902_1_1.cfg
    do
        [[ -f "$FW/$f" ]] && cp -a "$FW/$f" "$INITRAMFS/lib/firmware/$f"
    done
fi
# Device-side provisioner for the p24 bringup rootfs (run from the init console).
# Device-side provisioner (run from the initramfs console). Required, not optional:
# silently omitting it yields a console with no way to format/populate a rootfs.
[[ -f "$LINUX/sunstone-provision-p24.sh" ]] || {
    echo "FATAL: $LINUX/sunstone-provision-p24.sh missing." >&2
    exit 1
}
install -m 0755 "$LINUX/sunstone-provision-p24.sh" "$INITRAMFS/bin/sunstone-provision-p24"

( cd "$INITRAMFS" && find . | cpio -o -H newc --quiet ) | gzip -9 > "$LINUX/initramfs.cpio.gz"

echo
echo "rootfs:    $ROOTFS"
echo "initramfs: $LINUX/initramfs.cpio.gz"
du -sh "$ROOTFS" "$LINUX/initramfs.cpio.gz" 2>/dev/null || true
file "$ROOTFS/usr/bin/pacman" "$ROOTFS/usr/bin/bash" "$LINUX/initramfs.cpio.gz"
