# CHECKPOINT — 2026-09-26 16:30 — resume target: the dark Omarchy panel (DSI DDP component chain)

Written at a natural stop. The tablet's console went silent and a software reboot did not
 demonstrably take, so **the next session starts with the user power-cycling the tablet**
(20-30 s hold, then Power). Nothing is left half-written on the device.

---

## 0. Read this first: exact state of the tablet

* `p20` holds **`linux/boot-rdmafix-p20.img`**, 15,659,008 B,
  sha256 `5fbc1f55c00ead8fa723af44ff26c7d878e11e257cc124ca664ba0f40732aaaf`
  (verified by reading the first `size` bytes back off `/dev/mmcblk0p20` and comparing
  with the host file). This image contains **patches 0033-0043** and is **untested** — it
  has never been booted.
* The last kernel confirmed running was **#17** (the 0042/CRTC image,
  `boot-crtcfix-p20.img`, sha `7f468b9e…`). It booted fine and had `wlan0`; the console was
  slow/flaky from the start of that boot, then went fully silent.
* `systemctl reboot` was issued at ~16:18 and produced **no reply at all** (not even the
  echo). `0525:a4a7` stayed enumerated but CDC ACM returned **0 bytes in both directions**
  for >10 min. So it is unknown whether it rebooted, hung, or lost its getty.
* Do **not** trust the software reboot path again on this tablet; the physical cycle is the
  only reliable one, and the console is the only way in.

## 1. What is finished and verified

**MT7902 WiFi works.** Kernel #9 and later:

```
NET=lo wlan0
mt7921s mmc2:0001:1: HW/SW Version: 0x8a108a10, Build Time: 20251212032046a
mt7921s mmc2:0001:1: WM Firmware Version: ____000000, Build Time: 20251212032127
```

WiFi host is **mmc2** (mmc0 = eMMC, mmc1 = SD slot). The
`WIFI_MT7902_patch_mcu_1_1_hdr.bin ... error -2` lines are benign — that filename does not
exist, the driver falls back to the tablet's own `WIFI_RAM_CODE_MT7902_1.bin`.

Patches that made it work (all in `linux/patches/`, all registered in
`build-sunstone.sh` as `PATCHnn`):

| patch | file | what it does |
|---|---|---|
| 0033 | `0033-mmc-sunstone-mt8188-sdio-wlan.patch` | `mt8188-sdio` → `mt8183_compat` in mtk-sd.c; the host matched no `of_device_id` so `mmc_of_parse` never ran |
| 0034 | `0034-mmc-pwrseq-simple-reset-gpio-fallback.patch` | one `reset-gpios` + no `resets` phandle hits `__fwnode_reset_control_get()`'s `if (ret == -EINVAL) return ERR_PTR(ret)`, which ignores `optional`, so pwrseq died before its own GPIO fallback |
| 0036 | `0036-devlink-skip-unbindable-stub-suppliers.patch` | skip supplier fwnodes with **no `compatible`** — `dvfsrc-vcore` is a stub (`regulator-name`+`phandle` only) so the device-link check refused to call `msdc_probe` at all |

**Never use `fw_devlink=permissive` on the cmdline.** It got WiFi working first time, but
it relaxes every device link and the display chain then probed before its clock provider.
0036 does the same job for one unbindable stub and keeps clocks/regulators ordered.

## 2. The actual blocker for the desktop

`mtk_drm` never creates a DRM device, so there is no `cardN-DSI-1`, so
`sunstone-session` cannot start, so the panel is backlit and dark.

The indicator line, in `dmesg`:

```
mediatek-drm.3.auto: Not creating crtc 0 because component NN is disabled or missing
```

`NN` is an `enum mtk_ddp_comp_id`. In `mtk_crtc_probe()` every component in the DSI's DDP
path must have a DT node in `comp_node[]`, else the CRTC is not created (`return 0`).
No CRTC → `mtk_crtc_dma_dev_get()` NULL → `mtk_drm_drv.c:560` returns `-ENODEV` with the
**misleading** message `Need at least one OVL device`, then `adev bind failed: -19`,
`failed to add dsi_host component: -19`, and the panel module logs
`mipi_dsi_attach failed: -19 ... no card this attempt`.

Progress so far, component by component:

* `36` = `DDP_COMPONENT_OVL0` → fixed by **0042** (confirmed: the number moved)
* `53` = `DDP_COMPONENT_RDMA0` → fixed by **0043** (flashed, **untested**)

**The lesson that cost the most time:** there are **two** tables, and a component needs
*both*.
1. `mtk_ddp_comp_dt_ids[]` in `mtk_drm_drv.c` — gives the node a *component identity*
   (`mtk_drm_of_get_ddp_comp_type()`; an unknown compatible is skipped outright).
2. the component's own `of_match_table` (e.g. `mtk_disp_ovl_driver_dt_match`) — so
   `comp->dev` is non-NULL.

Binding the OVL driver alone (0040) changed nothing, because the classifier still left
`comp_node[OVL0]` NULL. Both tables got the entry in 0042/0043.

**Recurring theme: the Amazon `vendor_boot` DTB names display blocks with strings upstream
does not have** — `mediatek,mt8188-sdio`, `mediatek,mt8188-mipi-tx`, `mediatek,mdp_ovl0`,
`mediatek,mdp`. Eight of the ten new patches are that, and nothing else.

`mtk_ddp_comp_get_id()` resolves the id without help: the stem for a type is in
`mtk_ddp_comp_stem[]` (`"ovl"`, `"rdma"`, …); the nodes carry no alias, so the id falls
through to the first entry of that type in `mtk_ddp_matches[]`, which is the `-0`
component. No alias work needed.

## 3. First move next session

1. User power-cycles the tablet.
2. `ACM_DEV=/dev/ttyACM0 bash docs/lab/rsh.sh 'uname -v | cut -c1-12; ls /sys/class/drm/; ls /sys/class/net/'`
   → expect **#18**, `wlan0` present.
3. `dmesg | grep "Not creating crtc"` → **the component number is the progress signal.**
   - number advanced → fill in that component the same way (check the node's `compatible`
     under `/sys/firmware/devicetree/base/*/`, confirm the string is unique in the tree,
     then add it to *both* tables).
   - line gone + a `cardN-DSI-1` connector appears → the DRM device assembled; then check
     `systemctl is-active sunstone-session`.
   - new failure text (e.g. `Component ... not initialized`) → the classifier entry
     landed but the *driver* table needs the same string.
4. Note the dmesg ring can contain **restored** lines from earlier boots (the kmsg-dump
   patches write `p24` / `SUNSTONE-KMSG`), so a stale-looking `-ENXIO` may not be live.
   Confirm with sysfs state (`readlink <dev>/driver`) before acting on it.

## 4. If the chain stalls — the two better options

**Option B (preferred over more chain-walking): bypass the CRTC gate.**
The `Need at least one OVL device` check exists only so the CRTC has a DMA-capable device
for pixel memory. But `sunstone_drm_gate.ko`'s own message states the design intent:
*"load the panel driver with drm=1 to build the card"* — the panel module was always meant
to build the card and program the DSI itself. Today it cannot, because `mtk_drm`'s device
does not exist at all. So: make the `dma_dev` check at `mtk_drm_drv.c:563` non-fatal so a
CRTC-less DRM device registers, and see whether `panel_pwr_nt36523b.ko` then attaches and
drives the panel on its own. **One localised patch** instead of chasing every component.

Unanswered question that decides it, and costs nothing to answer: does the panel module
supply its own encoder/CRTC? Pull it and look —
`docs/lab/fetch-file.sh` for `/lib/modules/7.2.3-dirty/extra/panel_pwr_nt36523b.ko`, then
`nm`/`strings` it for `drm_crtc`/`drm_encoder`/`drm_connector`/`drm_dev_register`.
**This inspection should have happened before the DSI work began.**

**Option C: sidestep the panel.** `mtk_dp.c` in this kernel has MT8188 DP support
(`mt8188_dp_data`, `mt8188_dp_efuse_fmt`). If the QinHeng USB-C dock exposes DP alt mode,
an external monitor could give a working desktop through a path that is not broken.
Worth ten minutes if a dock and a display are on hand.

**Option D:** revert to the donor and run headless with working WiFi.

## 5. Also unfinished, and easy

`wpa_supplicant` is staged on the tablet at `/root/pkgs/` but never installed, so the
tablet still has **no network**:

* `wpa_supplicant-2:2.12-1` (1,865,832 B, sha `d5c3968f…`) — host copy at
  `~/AI/_wifi-scratch/wpa_supplicant.pkg.tar.xz`
* `pcsclite-2.5.2-1` (103,324 B, sha `17650c83…`) — needed because `wpa_supplicant`
  hard-requires `libpcsclite.so.1` (confirmed from its ELF `NEEDED` list); all its other
  deps (`libnl-3`, `libnl-genl-3`, `libnl-route-3`, `libssl`, `libcrypto`, `libdbus-1`,
  `libreadline`) are already present
* `pacman` is v7.1.0 and works offline for a local file: `pacman -U --noconfirm
  /root/pkgs/*.pkg.tar.xz`
* the tablet's `pacman.conf` points at `mirror.archlinuxarm.org`, which is **unreachable**
  from the host (HTTP 302, HTTPS `http=000`). `https://mirrors.tuna.tsinghua.edu.cn/
  archlinuxarm/aarch64` works. Arch ARM repo layout is the old style:
  `<repo>/<repo>.db.tar.gz` and `<name>-<ver>-<rel>-aarch64.pkg.tar.xz` directly under
  `<repo>/` — **not** `extra/os/Packages.db`.

## 6. Tooling built this session (all reusable)

* **`docs/lab/push-fast.sh`** — the reason any of this was possible. 75 KB per batch,
  verifies the device's **own** accumulated byte count after every batch, resumable from
  that count, sha256-gated, `stty -echo` to halve traffic. With `acm.py sendack` it runs at
  **~82-125 KB/s: 15.6 MB in ~4 minutes**. The original path measured **360 B/s ≈ 12 h**.
* **`acm.py sendack <cmd> <sentinel> <cap>`** — returns the instant the device's sentinel
  appears instead of draining a fixed window. That one change took ~9.4 s/batch to
  ~0.6 s/batch.
* `acm.py`: `ACM_DUMP` is now overridable and the dump write is non-fatal. This host's
  `/tmp` is a tmpfs with a **per-user quota**, so the old hardcoded `/tmp/acm-last.txt`
  raised `OSError` *after* printing its reply and aborted every send.
* **`docs/lab/q.py`** — run one command over the console with the OSC 3008 systemd escape
  noise stripped. Those escapes are why `grep` on `acm.py` output kept returning nothing
  on a tablet that was answering perfectly well. (Note: pass simple commands; a complex
  one with nested quotes can break the host-side invocation.)
* Three real console limits, all respected by `push-fast.sh`: `MAX_ARG_STRLEN` is 131072 B
  so one argv entry must stay under it; base64 lines must stay <1800 chars or the device
  shell hangs in quote-continuation; and only **one** reader may talk to `ttyGS0`, so never
  touch the console while a push is running.
* `TMPDIR` must be set off `/tmp` (see the quota above) — the build uses
  `TMPDIR=~/AI/_wifi-build2`.

## 7. Build / flash recipe that works

```bash
cd .
# edit the tree at ~/AI/_wifi-scratch/verify, then:
python3 tools/regen-patch.py ~/AI/_wifi-scratch/verify linux/patches/00NN-*.patch
#   (regen also canonicalises; when hand-writing a patch, generate it mechanically:
#    keep a pristine copy, edit in place, then `diff -u` — hand-written hunk context
#    failed to match repeatedly)
cd ~/AI/_wifi-scratch/verify
make O=~/AI/_wifi-build2 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
     TMPDIR=~/AI/_wifi-build2 -j"$(nproc)" Image     # 7-8 s incremental
cd .
python3 linux/mkboot-kernel-swap.py linux/boot-A-cma64.img \
        ~/AI/_wifi-build2/arch/arm64/boot/Image linux/boot-<tag>-p20.img
ACM_DEV=/dev/ttyACM0 bash docs/lab/push-fast.sh linux/boot-<tag>-p20.img /tmp/x.img
# then dd to /dev/mmcblk0p20 and verify:
ACM_DEV=/dev/ttyACM0 bash docs/lab/rsh.sh 'head -c <size> /dev/mmcblk0p20 | sha256sum'
```

Do **not** pass `LLVM=1` (the host has no `lld`; the project's own `build-sunstone.sh`
HOSTTOOLCHAIN path uses GCC and takes `Image` as its first argument, not `dtbs`).
Do **not** write `p6` (`boot_para`, magic `0x02767009`) — the field map is untrustworthy
and it is the boot path. fastboot is not a usable route on this tablet: LK only exposes its
CDC-ACM gadget, `fastboot devices` never enumerates, and the `0e8d:2000` MediaTek BROM
window seen while holding Vol-Down+Power lasted ~5 s.

## 8. Rollback images (all on the host, all readback-verified when flashed)

| image | kernel | sha256 (short) | notes |
|---|---|---|---|
| `boot-A-cma64.img` | #7 | `90cec765` | stock donor; boots, dark panel, no WiFi |
| `boot-A-dtcompat.img` / `boot-A-patched.img` | — | `37f18223` / `51c43146` | match p20's *original* geometry |
| `boot-wifi3-p20.img` | #10 | `7c7764b2` | WiFi + `fw_devlink=permissive` (do not reuse) |
| `boot-dsifix-p20.img` | #13 | `0338217c` | + 0037/0038 |
| `boot-dphyfix-p20.img` | #14 | `26985d4e` | + 0039 |
| `boot-ovlfix-p20.img` | #15 | `c6a44e9a` | + 0040 |
| `boot-ovlirq-p20.img` | #16 | `639d3e4f` | + 0041 |
| `boot-crtcfix-p20.img` | #17 | `7f468b9e` | + 0042 |
| `boot-rdmafix-p20.img` | **#18?** | `5fbc1f55` | + 0043 — **in p20 now, never booted** |

Object-hash baseline for "did I change the display path by accident":
`~/AI/_wifi-stale/good-objects.sha256` (8140 entries). It proved
`mtk_dsi.o`, `mtk_drm_drv.o`, `mtk-mmsys.o` and `clk-mt8188-vdo0.o` were byte-identical
to the donor's, which is how the dark panel was shown to be **pre-existing** rather than a
regression from the WiFi work. Re-check this after any display patch.

## 9. Unrelated fix kept along the way

The desktop session unit was failing with `FATAL: seatd did not create
/tmp/xdg-session/seatd.sock`. Cause: `systemd-logind` active, and seatd's builtin backend
cannot claim a seat logind owns. Fixed by masking `systemd-logind.service`
(`linux/rootfs/etc/systemd/system/systemd-logind.service -> /dev/null`, plus masked on the
device) and a defensive `systemctl stop systemd-logind.service` at the top of the seat
section of `linux/rootfs/usr/local/bin/sunstone-session.sh` (pushed, sha-verified). This
will matter again the moment a display card exists and the session actually tries to start.

Also deployed but currently inert: `linux/rootfs/usr/local/bin/sunstone-drm-gate-early.sh`
+ `sunstone-drm-gate-early.service` (arms `sunstone_drm_gate` in the 15-29 s window instead
of ~110 s). The unit is **not enabled**. Its insmod currently fails with ENODEV because
`mtk_drm`'s DRM device never registers — so with 0037-0041 in place it should no longer be
needed, and it is kept only as a fallback. Note the project's own `sunstone-gate.service`
has the same timing flaw (`After=multi-user.target`) and is not installed on the tablet.
