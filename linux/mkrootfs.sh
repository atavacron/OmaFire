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
# linux/initramfs/ is tracked: /init (canonical, edited in place), etc/e2fsck.conf and the
# provisioner. Only the binaries are (re)generated here, so never wipe the tree. This step used
# to rm -rf it and install a stale linux/initramfs-init.sh as /init, which silently dropped
# nodelalloc (p26 SEEK_DATA data loss), the fsck markers, and e2fsck/debugfs/tune2fs.
mkdir -p "$INITRAMFS"/{bin,sbin,etc,dev,proc,sys,tmp,usr/lib,lib/firmware}
install -m 0755 "$DL/busybox" "$INITRAMFS/bin/busybox"
for applet in sh ash mount umount mkdir mdev setsid cttyhack echo cat ls ln \
    sleep getty hostname dmesg reboot poweroff switch_root mknod chmod; do
    ln -sfn busybox "$INITRAMFS/bin/$applet"
done
[[ -f "$INITRAMFS/init" ]] || {
    echo "FATAL: $INITRAMFS/init missing (it is tracked in git; restore it)." >&2
    exit 1
}
chmod 0755 "$INITRAMFS/init"   # an agent umask writes 0600, and the kernel cannot exec that

# check_root's e2fsprogs, with their shared libraries, from the ALARM rootfs. Kept if already
# present (that set is the one tested on the device); tools/build-initramfs.sh refuses to pack
# without them.
if [[ -x "$ROOTFS/usr/bin/e2fsck" ]]; then
    for t in e2fsck debugfs tune2fs; do
        [[ -x "$INITRAMFS/sbin/$t" ]] || install -m 0755 "$ROOTFS/usr/bin/$t" "$INITRAMFS/sbin/$t"
    done
    # Resolve NEEDED libraries to a fixed point (readelf reads aarch64 ELF on any host).
    while :; do
        added=0
        for n in $(readelf -d "$INITRAMFS"/sbin/* "$INITRAMFS"/usr/lib/*.so* 2>/dev/null |
                   sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | sort -u); do
            if [[ $n == ld-linux-* ]]; then dst="$INITRAMFS/lib/$n"; else dst="$INITRAMFS/usr/lib/$n"; fi
            [[ -e $dst ]] && continue
            cp -L "$ROOTFS/usr/lib/$n" "$dst"
            added=1
        done
        (( added )) || break
    done
    [[ -e "$INITRAMFS/lib/ld-linux-aarch64.so.1" ]] ||
        cp -L "$ROOTFS/usr/lib/ld-linux-aarch64.so.1" "$INITRAMFS/lib/"
else
    echo "WARNING: no e2fsck in $ROOTFS; keeping the initramfs's own e2fsprogs" >&2
fi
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
