# CHECKPOINT — 2026-09-26 — MT7902 WiFi: driver runs, p20 flashed and verified, awaiting power-cycle

Goal for this step: "why so long?" → finish the WiFi bring-up that the flash was for.

**State at stop: the WiFi driver is confirmed working on the tablet (kernel #9 probe +
firmware load), but that kernel carried a global `fw_devlink=permissive` that broke the
display. A narrow replacement for it is built, packed, pushed and flashed to p20 with a
readback-verified sha256. The only remaining step is a physical power-cycle and a
verification pass.** Nothing is left half-done: p20 currently holds a self-consistent
image whose bytes were read back off the eMMC and compared to the host.

---

## 1. Where the tablet is right now

`p20` = `linux/boot-wifi3-p20.img`, 15,659,008 B,
sha256 `99ebda0d4c4376fa61c98389cf011f4b9d279393dea831875ae4d85bd9ae6133`
(read back with `head -c <size> /dev/mmcblk0p20 | sha256sum` on the device — matches the
host file exactly).

That image is the donor `boot-A-cma64.img` with **only** the kernel replaced
(kernel 12,567,262 → 13,176,980 B). Ramdisk, cmdline and every other header field are the
donor's, verbatim. It contains kernel **#10** = the WiFi kernel + pwrseq patch 0034 +
devlink patch 0036, and its cmdline is the plain donor one — **no `fw_devlink` flag**.

Rollback, all on the host, all known-bootable:
* `linux/boot-A-cma64.img` — the donor (sha `90cec76542edffb5`)
* `linux/boot-A-dtcompat.img`, `linux/boot-A-patched.img` — match p20's *old* geometry
  (kernel 12,566,235 / ramdisk 2,471,401), sha `37f182233a47390c` / `51c4314667ff79dc`
* `linux/boot-wifi2-p20.img` — the WiFi kernel **with** `fw_devlink=permissive`, sha
  `7c7764b257d5e518`. This is what is in p20 *right now*: WiFi works, display is dark.

## 2. What is proven working (kernel #9, from the previous flash)

`pwrseq` and devlinks fixed ⇒ the MT7902 came up for real:

```
NET=lo wlan0
mt7921s mmc2:0001:1: Direct firmware load for mediatek/WIFI_MT7902_patch_mcu_1_1_hdr.bin failed with error -2
mt7921s mmc2:0001:1: HW/SW Version: 0x8a108a10, Build Time: 20251212032046a
mt7921s mmc2:0001:1: WM Firmware Version: ____000000, Build Time: 20251212032127
```

Note the host is **mmc2**, not mmc1: mmc0 is the eMMC, mmc1 the SD slot, mmc2 the WiFi
SDIO host. The `-2` (ENOENT) lines are benign — `WIFI_MT7902_patch_mcu_1_1_hdr.bin` is
not present under that name, the driver fell back to the RAM-code blob and the chip
answered with its version strings. The tablet's own
`/usr/lib/firmware/mediatek/WIFI_RAM_CODE_MT7902_1.bin` is what got loaded.

**So the three original blockers are all resolved:** the SDIO host now instantiates
(`mt8188-sdio` binding, patch 0033), the pwrseq resets the chip (patch 0034), and the
supplier deferral no longer blocks probe.

## 3. Why kernel #9 has no display, and what replaced the fix

To get past the supplier deferral I first used the command line:
`fw_devlink=permissive` (`early_param("fw_devlink", …)` in `drivers/base/core.c:1738`).
It works — and it is too blunt. It relaxes *every* device link on the board, so the
display chain probed before its clock provider and died:

```
platform 1c008000.disp_dsi0: deferred probe pending: mtk-dsi: Failed to get hs clock
```

Backlit dark, no desktop. That is the regression, and it is a direct consequence of the
flag rather than of anything in the WiFi path.

**Replacement — `linux/patches/0036-devlink-skip-unbindable-stub-suppliers.patch`** (new,
registered in `linux/build-sunstone.sh` as `PATCH36`). One condition in
`fwnode_links_check_suppliers()`, `drivers/base/core.c`:

```c
 	list_for_each_entry(link, &fwnode->suppliers, c_hook)
-		if (!(link->flags &
-		      (FWLINK_FLAG_CYCLE | FWLINK_FLAG_IGNORE)))
+		if (!(link->flags & (FWLINK_FLAG_CYCLE | FWLINK_FLAG_IGNORE)) &&
+		    fwnode_property_present(link->supplier, "compatible"))
 			return link->supplier;
```

Rationale: a supplier node with **no `compatible`** cannot ever be bound by a driver, so
waiting for it is waiting forever. The WiFi host's `dvfsrc-vcore-supply` points at
exactly such a stub — `regulator-name` and `phandle` and nothing else. Note this is *not*
fixable by enabling `CONFIG_REGULATOR_MTK_DVFSRC`: that driver's match table covers
`mt6873/mt6893/mt8183/mt8192/mt8195/mt8196` and the live node declares
`mediatek,mt8188-dvfsrc`, so it would not bind either. There is no `fw_devlink` property
on the node and the config is not strict, so the default strictness was the only thing
enforcing the wait.

Only unbindable suppliers are skipped; clocks, regulators and every other real supplier
keep strict ordering, so the DSI/clock chain gets its ordering back.

**Also in kernel #9 → #10: `linux/patches/0034-mmc-pwrseq-simple-reset-gpio-fallback.patch`**
(registered as `PATCH34`). `mmc_pwrseq_simple_probe()` sees exactly one `reset-gpios`, so
it prefers the reset framework via
`devm_reset_control_get_optional_shared(dev, NULL)`. With `con_id == NULL` and no
`resets` property, `__fwnode_reset_control_get()` (`drivers/reset/core.c:1139`) leaves
`index = -EINVAL`, the "resets" lookup returns `-EINVAL`, and its
`if (ret == -EINVAL) return ERR_PTR(ret);` ignores the `optional` flag entirely. The
probe therefore died with `-EINVAL` before reaching the GPIO fallback the same function
documents. Patch 0034 treats any failure as "no reset provider" so the GPIO path runs
(pin 71 of `pinctrl@10005000`, active-high).

## 4. Next session: exact resume steps

1. **Ask the user to power-cycle the tablet** (Power ~15 s to off, then Power; no volume
   keys). Do not reboot from the shell.
2. `ACM_DEV=/dev/ttyACM0 bash docs/lab/rsh.sh 'uname -v'` → expect **#10**.
3. Check **both** outcomes, they are independent and both matter:
   * display: `ls /sys/class/drm` should show `card1-DSI-1`; `systemctl is-active
     sunstone-display-up sunstone-session`; dmesg must have **no**
     `1c008000.disp_dsi0 ... Failed to get hs clock`.
   * WiFi: `ls /sys/class/net` → `wlan0`; dmesg → `mt7921s mmc2:0001:1` and the
     `HW/SW Version` line.
4. If the display is back and `wlan0` is present, the remaining work is **association
   only** — there is no driver work left.
5. Then push the supplicant: `wpa_supplicant 2.12` aarch64 is already downloaded at
   `~/AI/_wifi-scratch/wpa_supplicant.pkg.tar.xz` (1,865,832 B, sha
   `d5c3968fb3c9292c1097da0d…`) because the tablet cannot download it without WiFi.
   Deps per the repo DB: glibc, libdbus, libnl, openssl, pcsclite, readline — glibc,
   libnl and openssl are present; **libdbus / pcsclite / readline still need checking** on
   the device, and may need pushing too. The tablet's `/etc/pacman.conf` points at
   `mirror.archlinuxarm.org`, which is unreachable from the host (HTTP 302, HTTPS
   `http=000`); `https://mirrors.tuna.tsinghua.edu.cn/archlinuxarm/aarch64` works and is
   where the package came from. Arch ARM uses the old repo layout: `<repo>/<repo>.db.tar.gz`
   and `<name>-<ver>-<rel>-aarch64.pkg.tar.xz` directly under `<repo>/`, **not**
   `extra/os/Packages.db`.

## 5. Why the transfer tooling was rebuilt (it is the reason anything got done)

Pushing 15.6 MB over the ACM console first measured **360 B/s ≈ 12 h**. Four separate
bugs, all found by measuring rather than reading:

* `acm.py` drains its **entire** wait window and only then returns — a trivial 8-byte
  send costs **12.46 s**. `push-big.sh` (30 KB per 12 s) therefore needed 2.3 h of pure
  sleeping.
* A hardcoded `timeout 90` around the driver was **shorter** than the 120 s read window it
  was asked for, so the driver was killed mid-drain and returned an empty string, which
  reads exactly like a device that never answered.
* `acm.py`'s console dump was hardcoded to `/tmp`, which on this host is a tmpfs with a
  **per-user quota** ("Disk quota exceeded"), so it raised `OSError` *after* printing its
  reply and aborted every send. Now `ACM_DUMP`-overridable and the write is non-fatal.
* Batches of 100 KB in 4 s **silently lost 95% of the data** (2 MB sent → 124 KB landed)
  and then wedged the console inside `cat`, because the device cannot absorb that fast
  and mangled heredoc terminators are unrecoverable without Ctrl-C.

`docs/lab/push-fast.sh` (new) does 75 KB per batch, verifies the device's **own**
accumulated byte count after every batch, aborts on a short read, is **resumable** from
that count, and gates on sha256. It also uses `stty -echo` to halve the traffic. Verified
end-to-end twice. `acm.py sendack <cmd> <sentinel> <cap>` (new mode) returns the instant
the device confirms instead of waiting out a window — that alone took the push from
~9.4 s/batch to ~0.6 s/batch (**~125 KB/s**, 15.6 MB in ~4 min).

Three real limits to respect if this is extended: `MAX_ARG_STRLEN` is 131072 B so one
argv entry (the whole heredoc) must stay under that; base64 lines must stay under 1800
chars or the device shell hangs in quote-continuation; and only **one** reader may talk
to `ttyGS0` at a time, so never touch the console while a push is running.

## 6. Unrelated fix made along the way (keep it)

The desktop's `sunstone-session` unit was failing with
`FATAL: seatd did not create /tmp/xdg-session/seatd.sock`. Cause: `systemd-logind` was
active, and seatd's builtin backend cannot claim a seat logind owns — it logs
"seatd started" and then never creates its socket. Fixed by masking
`systemd-logind.service` (added `linux/rootfs/etc/systemd/system/systemd-logind.service
-> /dev/null`, masked on the device) plus a defensive
`systemctl stop systemd-logind.service` at the top of the seat section in
`linux/rootfs/usr/local/bin/sunstone-session.sh` (pushed and sha-verified on the device).
Session and Hyprland confirmed running afterwards.

## 7. Also settled: the boot mystery

A plain power-cycle boots `p20` → the project initramfs → `switch_root` into p26, so
**p20 is the authoritative boot path**. The "GrokOS" system seen earlier was an artifact
of LK's `bootreason=usb` path, not what p20 points at now: p20's ramdisk region is
byte-identical to `linux/initramfs.cpio.gz` (sha `3b4186f2dcab35667…`), and the
running `/init` in that state was a 2,847-byte GrokOS wrapper running
`/bin/grok-init` (PID 1) with `[1] WiFi + OAuth` — an environment with no
`mt7921s.ko`, no `wpa_supplicant`, no `cfg80211` and no SDIO host, so its WiFi option
could never have worked. fastboot is **not** a usable route on this tablet: LK only
exposes its CDC-ACM gadget, `fastboot devices` never enumerates, and the
`0e8d:2000` MediaTek BROM window seen while holding Vol-Down+Power lasted ~5 s. Writing
p20 over the console is the working path. Do **not** write `p6` (`boot_para`,
magic `0x02767009`) — the field map is not trustworthy and it is the boot path.

---

# ADDENDUM — 2026-09-26 later: WiFi WORKS; the dark panel is a pre-existing, separate bug

## A. The headline: MT7902 WiFi is fixed and verified

On kernel #9+ the MT7902 comes up for real:

```
NET=lo wlan0
mt7921s mmc2:0001:1: HW/SW Version: 0x8a108a10, Build Time: 20251212032046a
mt7921s mmc2:0001:1: WM Firmware Version: ____000000, Build Time: 20251212032127
```

The host is **mmc2** (mmc0 = eMMC, mmc1 = SD slot, mmc2 = WiFi SDIO). The
`WIFI_MT7902_patch_mcu_1_1_hdr.bin failed with error -2` lines are benign: that filename
does not exist, the driver falls back to the tablet's own
`WIFI_RAM_CODE_MT7902_1.bin`, and the chip answers with its version strings.

Three patches were needed, all in `linux/patches/` and all registered in
`build-sunstone.sh`:
* **0033** `mt8188-sdio` -> `mt8183_compat` in mtk-sd.c: the WiFi SDIO host never matched
  any `of_device_id`, so `mmc_of_parse` never ran and the chip was invisible.
* **0034** `pwrseq_simple`: with one `reset-gpios` and no `resets` phandle,
  `devm_reset_control_get_optional_shared(dev, NULL)` hits
  `__fwnode_reset_control_get()`'s `if (ret == -EINVAL) return ERR_PTR(ret)`, which ignores
  the `optional` flag — so the probe died before reaching the GPIO fallback the same file
  documents.
* **0036** `fwnode_links_check_suppliers()`: skip supplier fwnodes with no `compatible`.
  The DSI/WiFi host's `dvfsrc-vcore-supply` points at a **stub** node (`regulator-name` +
  `phandle` only) that no driver can ever bind, so the device-link check refused to call
  `msdc_probe` at all. Enabling `CONFIG_REGULATOR_MTK_DVFSRC` would *not* help: its table
  covers mt6873/6893/8183/8192/8195/8196 and the node says `mediatek,mt8188-dvfsrc`.

**Do not use `fw_devlink=permissive` on the command line.** It works, and it is how WiFi
first came up, but it relaxes every device link on the board and the display chain then
probed before its clock provider (`mtk-dsi: Failed to get hs clock`). Patch 0036 does the
same job for one unbindable stub and leaves clocks/regulators strictly ordered.

## B. The dark panel is NOT a regression from the WiFi work

This is the important correction. Rolled back to the stock donor
`boot-A-cma64.img` (sha `90cec76542edffb5`), the panel is *still* backlit-dark with the
identical `mtk-dsi: Failed to get hs clock`. The object baseline in
`~/AI/_wifi-stale/good-objects.sha256` (8140 entries) confirms the display path
was never touched: `mtk_dsi.o`, `mtk_drm_drv.o`, `mtk-mmsys.o` and `clk-mt8188-vdo0.o` are
all **byte-identical** to the donor's. Booting back through the journal corroborates it —
the working-desktop boot has zero `hs clock` lines, all later boots have one, on either
kernel.

## C. The DSI dependency chain, link by link

Each boot moved the failure exactly one link further along, which is how it was solved.
Current state on kernel #16: DSI binds, DPHY binds, OVL binds, `wlan0` present, boots
reliably — and the DRM device still does not assemble.

1. **`mtk_clk_pdev_probe` silent `-EINVAL`** (patch 0037). The clock pdev's kobject is
   `clk-mt8188-vdo0.2.auto` but the driver's id_table entry is `clk-mt8188-vdo0`, and
   `platform_match()` needs an exact match. The old code then did a bare
   `return -EINVAL` with no `dev_err()`, so: no bind, **no dmesg**, and nothing on
   `/sys/kernel/debug/devices_deferred`. Fixed with a prefix match.
2. **DSI `hs` clock** (patch 0038). The node's `clocks` is 5 cells against 3
   `clock-names` (`engine,digital,hs`) and its phandles resolve to `syscon`/`cpu` nodes, so
   `hs` is unsatisfiable. Made optional and guarded the one user (`clk_set_rate`); the panel
   module programs the DSI itself, so it does not need it.
3. **MIPI-DPHY** (patch 0039). `CONFIG_PHY_MTK_MIPI_DSI=y` and the driver registers, but
   its table had only mt2701/mt8173/mt8183 while the DTB says `mediatek,mt8188-mipi-tx`.
   Added mt8188 + mt8195 -> `mt8183_mipitx_data`.
4. **Display OVL** (patch 0040). DTB says `mediatek,mdp_ovl0`; the table had only
   `mt*-disp-ovl`. Added -> `mt8195_ovl_driver_data`. Register risk is nil: mt8183, mt8192
   and mt8195 all use `.addr = DISP_REG_OVL_ADDR_MT8173`, differing only in formats/blend.
5. **OVL IRQ** (patch 0041). The node has *no* `interrupts` property at all, so
   `platform_get_irq()` returns a permanent `-ENXIO` and the probe bailed:
   `mediatek-disp-ovl 14009000.mdp_ovl0: error -ENXIO: IRQ index 0 not found`. Made it
   optional. `platform_get_irq_optional()` alone is wrong here — it maps a missing property
   to 0, which would make `devm_request_irq()` request IRQ 0.

Note the recurring theme: **the Amazon vendor_boot DTB names blocks with strings upstream
does not have.** Four of the five fixes were exactly that.

## D. Where it actually stops, and why one more string will not fix it

With the OVL bound, `mtk_drm` still fails:

```
mediatek-drm.3.auto: Need at least one OVL device
mediatek-drm.3.auto: adev bind failed: -19
drm: *ERROR* failed to add dsi_host component: -19
panel_pwr_nt36523b: mipi_dsi_attach failed: -19 ... no card this attempt
```

The message is misleading: the OVL *is* bound. `mtk_drm_drv.c:560` needs a **DMA-capable
device** for the CRTC:

```c
	crtc = drm_crtc_from_index(drm, 0);
	if (crtc) dma_dev = mtk_crtc_dma_dev_get(crtc);
	if (!dma_dev) { ret = -ENODEV; dev_err(drm->dev, "Need at least one OVL device\n"); }
```

and `mtk_crtc->dma_dev` is set at `mtk_crtc.c:1110` from
`mtk_ddp_comp_dma_dev_get(&priv->ddp_comp[path[0]])`. The comment right above it is the
giveaway:

> Default to use the first component as the dma dev. **In the case of ovl_adaptor sub
> driver**, it needs to use the dma_dev_get function to get representative dma dev.

So on this generation the DMA dev belongs to the **ovl_adaptor**, not to a raw OVL. The
adaptor is bound to nothing, and its table is a different shape again:

```
mediatek,mt8188-disp-padding   (OVL_ADAPTOR_TYPE_PADDING)
mediatek,mt8195-disp-ethdr     (ETHDR)
mediatek,mt8195-disp-merge     (MERGE)
mediatek,mt8195-vdo1-rdma      (MDP_RDMA)
```

whereas the DTB's generation-2 nodes are `mediatek,mdp_ovl0`,
`mediatek,svpp1_mdp_ovl`, and `mediatek,mt8188-pseudo-ovl-larb` (the pseudo-OVL/LARB
nodes, which also show up in the power-controller log as
`sync_state() pending due to disp_pseudo_ovl_l2/l3`).

**This is where the one-liner pattern ends.** The remaining work is understanding the
MT8188 gen2 display pipeline and mapping it onto upstream's ovl_adaptor/DDP abstractions
(or writing a new binding), not adding another `compatible`. The
`mmsys_dev_num 2 -> 1` rewrite in `sunstone_drm_gate.ko` is the same fragility seen from
another angle: ddp_comps are matched by mmsys, and the gate has to patch that at ~110 s
because the number is wrong.

## E. Useful tooling built along the way

* `docs/lab/push-fast.sh` — 75 KB/batch, per-batch device-side byte-count check, resumable,
  sha256-gated. With `acm.py sendack` (returns on the device's sentinel instead of waiting
  out a window) it runs at ~82-125 KB/s: **15.6 MB in ~4 minutes**, versus the 12 hours the
  original path implied.
* `docs/lab/q.py` — run one command over the console and print it with the OSC 3008 escape
  noise stripped. The systemd shell-integration escapes were why `grep` on `acm.py` output
  kept returning nothing on a tablet that was answering perfectly well.
* `linux/rootfs/usr/local/bin/sunstone-drm-gate-early.sh` + its unit — arms
  `sunstone_drm_gate` in the 15-29 s window instead of ~110 s. Kept as a belt-and-braces
  path; with 0037-0041 it should no longer be needed. The project's own
  `sunstone-gate.service` has the same timing flaw (`After=multi-user.target`) and is not
  installed on the tablet at all.
* Staged on the tablet at `/root/pkgs/`: `wpa_supplicant-2:2.12-1` (sha `d5c3968f…`) and
  `pcsclite-2.5.2-1` (sha `17650c83…`). `wpa_supplicant` hard-requires `libpcsclite.so.1`
  (confirmed from its ELF NEEDED list); everything else it needs is already present.
  Association is the only remaining step after a working kernel — **it has not been done
  yet**, so there is still no network on the tablet.

## F. Boot images currently on the host

| image | kernel | notes |
|---|---|---|
| `boot-A-cma64.img` | #7 | stock donor, dark panel, no WiFi. sha `90cec765…` |
| `boot-wifi3-p20.img` | #10 | WiFi + fw_devlink=permissive. sha `7c7764b2…` |
| `boot-dsifix-p20.img` | #13 | + 0037/0038. sha `0338217c…` |
| `boot-dphyfix-p20.img` | #14 | + 0039. sha `26985d4e…` |
| `boot-ovlfix-p20.img` | #15 | + 0040. sha `c6a44e9a…` |
| `boot-ovlirq-p20.img` | #16 | + 0041. **currently flashed to p20.** sha `639d3e4f…` |

Every one was verified by reading the first `size` bytes back off
`/dev/mmcblk0p20` on the device and comparing sha256 with the host file.
