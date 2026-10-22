# Kernel #29

#28 (`../kernel-28/`, patches 0001-0004, copied here) with one config change:
`CONFIG_TYPEC_RT1711H=m` (was `=y`), and `CONFIG_LOCALVERSION="-sunstone29"`.

Why: v2-AO (kernel #28, the HUSB311 built in) brought the Type-C port up from a cold boot, but
mtu3 failed its first probe ("clks of sts1 are not stable", -110) and the USB gadget (ACM
console) never came up; our kernel keeps LK's USB2 PHY setup, so later re-binds failed too.
On v2-AN the lab module showed mtu3 re-binding fine with the TCPC registered, attached, and
after PD hard resets: the trouble is the TCPC starting during mtu3's boot-time probe. As a
module, tcpci_rt1711h loads from the rootfs (udev, `of:…hynetek,husb311`) after mtu3 is up;
patch 0004 still catches a cable that is already attached.

Build: as `../kernel-27/README.md` with build29/stage29, `--mtime="2026-10-14 00:00:00 UTC"`.
Modules tar `f9f2bd007d98…` → `linux-sunstone29-modules` 7.2.3-1 (1446 modules: #28's set plus
`kernel/drivers/usb/typec/tcpm/tcpci_rt1711h.ko`), installed on the tablet.

**7.2.3-2 (2026-10-19):** `extra/goodix_fp_tee.ko` and `extra/sunstone_battery.ko` rebuilt from
3fb2231 (fingerprint driver survives unbind while open; battery capacity reaches 0/100%), with
`M=` against build29, `strip --strip-debug` (host GCC 16.2.0 vs the kernel's 16.1.0; no
MODVERSIONS, module signing or module BTF, so it loads). Same tar command; tar `f9f6e1f5888c…`,
the -1 tar kept as `_k20/modules-7.2.3-sunstone29-dirty.tar.pkgrel1`. Installed on the tablet
(`pacman -Qkk`: 0 altered) and in `build/prebuilt-pkgs/` for the image.

Boot image **v2-AP** (`linux/dtb-out/boot-v2-AP-typec-k29-p20.img`, sha256 `02dc6b56d5002038…`,
4241 pages) = kernel #29 + initramfs-25 + v2-AO's DT (DTB byte-identical). Staged as
`/root/lab/boot-v2AP.img`. **Flashed 2026-10-14 and verified:** `g_serial ready` at 0.22 s, UDC
`configured` (ACM console back), `tcpci_rt1711h` loaded as a module, port0 attached at boot
without a replug (sink, reverse, 3.0 A), USB power online, `/` nodelalloc, desktop and
`/dev/goodix_fp` up, no failed units. Fallbacks: `/root/lab/boot-v2AN.img` (kernel #27, no TCPC),
`boot-v2AM.img`.

**7.2.3-3 (2026-10-22):** `extra/sunstone_battery.ko` rebuilt the same way: the PM ops from
257e56a (the poll is cancelled on suspend, re-run on resume), which never reached the package —
-2 was built from 3fb2231, before them, and the tablet only had a hand-copied module — and the
battery supply renamed `battery` → `BAT0` so Omarchy's battery status, low-battery warning and
upower (`battery_BAT0`) find it. Only that file differs from -2 (`tar -tvf` diff). Tar
`b6862c965ec5…`; the -2 tar kept as `_k20/modules-7.2.3-sunstone29-dirty.tar.pkgrel2`.
