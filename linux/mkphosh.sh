#!/bin/bash
# Host-only Phosh overlay on the Arch Linux ARM rootfs. Never talks to the tablet.
# Does not run omarchy-arm/install.sh (Hyprland).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ROOTFS="$ROOT/linux/rootfs"
MARKER="$ROOTFS/etc/sunstone-phosh-overlay"

if [[ ! -x "$ROOTFS/usr/bin/pacman" ]]; then
    echo "missing ALARM rootfs; run ./linux/mkrootfs.sh first" >&2
    exit 1
fi

# binfmt for aarch64 (idempotent)
docker run --privileged --rm tonistiigi/binfmt --install arm64 >/dev/null

# DNS: ALARM ships a symlink to systemd-resolved, which does not exist here
rm -f "$ROOTFS/etc/resolv.conf"
cat > "$ROOTFS/etc/resolv.conf" <<'EOF'
nameserver 1.1.1.1
nameserver 8.8.8.8
EOF

echo "==> pacman -S phosh phoc gnome-console iio-sensor-proxy mesa (qemu aarch64 chroot)"
docker run --rm --privileged --platform linux/arm64 \
    -v "$ROOTFS:/mnt" \
    debian:trixie \
    bash -c '
        set -euo pipefail
        mount -t proc proc /mnt/proc
        mount -t sysfs sysfs /mnt/sys
        mount --bind /dev /mnt/dev
        mount --bind /dev/pts /mnt/dev/pts 2>/dev/null || true
        chroot /mnt /usr/bin/bash -lc "
            set -euo pipefail
            export LANG=C
            if [[ ! -e /etc/pacman.d/gnupg/trustdb.gpg ]]; then
                pacman-key --init
                pacman-key --populate archlinuxarm
            fi
            pacman --disable-sandbox -Sy --noconfirm --needed \
                phosh phoc gnome-console iio-sensor-proxy mesa
            systemctl enable iio-sensor-proxy.service || true
            systemctl enable serial-getty@ttyS0.service || true
        "
    '

# Phosh 0.57 has no system phosh.service — only user units + phosh-session.
install -D -m 0644 "$ROOT/linux/sunstone-phosh.service" \
    "$ROOTFS/etc/systemd/system/sunstone-phosh.service"
install -d -m 0755 "$ROOTFS/etc/systemd/system/graphical.target.wants"
ln -sfn /etc/systemd/system/sunstone-phosh.service \
    "$ROOTFS/etc/systemd/system/graphical.target.wants/sunstone-phosh.service"
ln -sfn /usr/lib/systemd/system/graphical.target \
    "$ROOTFS/etc/systemd/system/default.target"
rm -f "$ROOTFS/etc/systemd/system/getty.target.wants/getty@tty1.service"

cat > "$MARKER" <<'EOF'
sunstone Phosh overlay
packages: phosh phoc gnome-console iio-sensor-proxy mesa
omarchy-arm/install.sh: not run
EOF

echo
echo "phosh overlay marker: $MARKER"
chroot_check() { :; }
file "$ROOTFS/usr/bin/phosh-session" "$ROOTFS/usr/bin/phoc" 2>/dev/null || \
    find "$ROOTFS/usr" -name 'phosh-session' -o -name 'phoc' | head
ls -l "$ROOTFS/etc/systemd/system/phosh.service.d/sunstone.conf"
du -sh "$ROOTFS"
