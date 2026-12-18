# Kernel #29

**Rebuild it:** `tools/build-kernel.sh` (phases `fetch,patch,config,kernel,extra,tar`;
see its header). It applies `0000` then `0001-0004` to a pristine Linux **v7.2.3**
tree, builds `Image` + modules with `k29.config`, builds the four out-of-tree
drivers the package ships, and stages the modules tar the `linux-sunstone29-modules`
PKGBUILD consumes. The DTB is not built here: it is compiled from the repo's own
board file by `tools/build-sunstone-dtb.sh`, and `tools/mk-boot-v2.py` packs the
boot image (`docs/DTB-PORT.md`). Until 2026-12-18 the base changes existed only as
uncommitted edits in a scratch tree; `0000` is that tree, made reproducible.

## The patch stack

| Patch | What | Origin |
|---|---|---|
| `0000-sunstone-base-v7.2.3.patch` | **The kernel, complete.** `git diff v7.2.3` of the tree that built #29 (`~/AI/_k20/src`, gitignored): 48 files — the three `drivers/firmware/` sunstone drivers (kmsg-cache, LED, splash) and their Makefile line, the display pipeline (`mtk_drm_drv`, `mtk_dsi`, `mtk_disp_{aal,ccorr,color,gamma,merge,ovl,ovl_adaptor,rdma}`), clocks (`clk-mtk`, `imp_iic_wrap`, `infra_ao`, `peri_ao`, `topckgen`), `ltrf216a` light sensor and its binding, `phy-mtk-mipi-dsi`, `phy-mtk-tphy`, `pwrseq_simple`/`mtk-sd` (eMMC + WiFi), `mtk-pm-domains`, `mt6359-regulator`, `mtk-pmic-wrap`, `lvts_thermal`, `mtu3` gadget fixes, `tcpci_rt1711h` (with the CC re-read), the OP-TEE REE clock control (`clk_ctrl.c`), the mtk-smi SMC layout, the vcodec VSI, `dd.c`/`core.c`/`driver.h` deferral tweaks, and the soundcard driver. It **reproduces the tablet's kernel byte for byte** with the original toolchain (below). It omits the stale in-tree DTS skeleton: the board file is `linux/arch/.../mt8188-amazon-sunstone.dts`, compiled separately. | Regenerated 2026-12-18 from `_k20/src` after a rebuild from the scratch tree `linux/upstream` came out 17.5 MB different (it carried 7 panfrost edits the build never had and lacked 20 build files). 48/48 files byte-identical to `_k20/src`. |
| `0001` | memory: mtk-smi legacy TF-A IOMMU SMC layout (video decode stage) | #25 — **already folded into `0000`**; kept as the record |
| `0002` | media: vcodec mt8188 extended VSI for the geralt SCP firmware | #25 — folded |
| `0003` | tee: optee MediaTek REE clock control (RPC 16); new `clk_ctrl.c` | #27 — folded |
| `0004` | usb: typec tcpci_rt1711h re-read CC once after probe (sink-only HUSB311) | #28 — folded; a `format-patch` mailbox |

`build-kernel.sh` applies **only `0000`** and refuses to build if any `0001+` patch
still applies on top (each one fails to: it is already there).

**Toolchain.** The tablet's kernel names its own: `aarch64-linux-gnu-gcc (GCC) 16.1.0,
GNU ld (Binutils) 2.47`. With that, the build is byte-identical to the kernel in
`boot-v2-AP-typec-k29-p20.img` (sha256 `414f525f…`, 38,134,272 B). With a newer GCC
(the host now has 16.2.0) it is the same kernel, same size, same version string, but
not the same bytes. The 16.1.0-1 package is in the Arch Linux Archive
(`archive.archlinux.org/packages/a/aarch64-linux-gnu-gcc/`); extract it, give it the
host's cross binutils with `-B/usr/aarch64-linux-gnu/bin` and the cross glibc with
`--sysroot=/usr/aarch64-linux-gnu` (kconfig's `CC_CAN_LINK` test needs `crt1.o`), and
pass that wrapper as `CROSS_COMPILE=`. Only `PAHOLE_VERSION` differs after `oldconfig`
(a probe stamp; `DEBUG_INFO_BTF` is off).

**Modules.** 1,458 of 1,460 `.ko` byte-identical to the package's tar. The two that
differ are `extra/goodix_fp_tee.ko` and `extra/sunstone_battery.ko`: the ones the
record below says were hand-rebuilt on the host with GCC 16.2.0 (one a 16.2.0/16.1.0
mix) while the kernel they load into is 16.1.0. A clean build produces the consistent
artefact; the PKGBUILD's pin stays at the package the tablet runs.

`k29.config` = `k28.config` with `CONFIG_LOCALVERSION="-sunstone29"`. With
`CONFIG_LOCALVERSION_AUTO=y` on a patched (uncommitted) tree the build reports
`7.2.3-sunstone29-dirty`, which is the directory name the PKGBUILD's `_kver` and the
tablet use; `build-kernel.sh` reads it from the build's `kernel.release`, not the config.

## Record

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
