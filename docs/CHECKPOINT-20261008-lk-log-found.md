# CHECKPOINT — 2026-10-08 — LK's own boot log found in RAM (`mdump` @ 0x7d2c0000)

Follows `CHECKPOINT-20261006-2350-own-dtb-night.md` §3 step 1 ("read LK's own log").
Device: p20 = v2-C (`095b6fea…`, boots to the desktop). Nothing was flashed in this session.

## 1. Where the bootloader logs actually are

| region | what it holds | readable from #19? |
|---|---|---|
| `log_store` mblock 0x13ffc0000 (256 KiB) | **not the log.** Uninitialised DRAM pattern | yes, but useless |
| 0x3ffc0000 (the 32-bit `buf_addr` in the SRAM header) | reads as zeros from the kernel | yes (`/dev/mem`), useless |
| SRAM 0x11d000 (`DBGC` ram_console, 4 KiB) | ram_console + log_store header at +0xf00 (`abcd1234`, pl log 0xb63c @0x20, lk log 0xb462 @0xb65c) | yes |
| **`mdump` 0x7d2c0000 (256 KiB)** | **magic `MDBH`, preloader log from +0x8, LK log from +0x1c000, through `[LK]jump to K64 0x40080000`** | **yes** |
| expdb p18 | zeros, plus a block of DRAM noise at +0x1200000 | — |

The `mdump` region comes from Amazon's p10 dtbo (`mdump-reserved-memory@0x7d2c0000`,
`amazon,mdump-reserved-memory`). LK writes its log there every boot regardless. Our DT also has a
static `mdump@7d2c0000` in `/reserved-memory`. It is not an mblock region, so it does not trip
`reserved_memory_conflict_check`.

Full LK log of a good v2-C boot: `docs/lab/lk-logs/lk-log-v2C-20261008.txt` (772 lines). The DT
steps in it: `lk_main_dtb` verify, `dtbo idx 3`, `dtb_overlay takes 27 ms`, then late
fixups (`PASS memory DTS node`, SSPM reserved status, videolfb, PTP, masp atag, `set dsi panel
index to dtb failed` (non-fatal), mrdump, `mblock_create`), the mblock table, cmdline, then
`lk finished --> jump to linux kernel 64Bit` at 3.45 s.

Also from that log: **`mrdump_ddr_rsv_fdt: set ddr_rsv = yes`**. DRAM is kept in self-refresh
across a watchdog reset (DDR reserve mode). On a cold boot the preloader logs `[DDR Reserve] ddr
reserve mode not be enabled yet`, `[RGU] g_rgu_status: 0`, `log_to_emmc flag 0x0`.

## 2. Tool: `linux/sunstone-mods/sunstone_logdump`

Read-only module, built against `~/AI/_wifi-build2` (#19, vermagic `7.2.3-dirty`).
On device: `/root/lab/sunstone_logdump.ko` (sha `7d20aac2…`). At load it copies regions into
vmalloc and exposes `/sys/kernel/debug/sunstone_logdump/{log_store,pstore,extra}`.
* `x_addr=0x7d2c0000 x_size=0x40000`: the `mdump` LK log.
* `x_addr=0x11d000 x_size=0x1000`: SRAM ram_console + log_store header.
* `scan=1 needle=<text>`: search all linear-mapped RAM (skips no-map) and print physical hits.
  This is how `mdump` was found.

## 3. Next: read the looping boot's traces from the rescue shell

The loop period (~18.7 s) fits either an LK hang until the watchdog bites, or a kernel that
dies before disarming the watchdog. Plan (needs operator approval for the p20 write and the
button presses):
1. `dd /root/lab/boot-v2B.img` (`2d2022ce…`) to p20, readback-verify. Power-cycle.
2. Let it loop twice (each loop is a watchdog reset with DDR reserve).
3. Enter the rescue shell. First try **holding only Vol-Down** while it loops, so the next
   watchdog reset lands in p21 with DRAM retained; fall back to Power+Vol-Down (long-press,
   likely a cold reset).
4. In the rescue shell: mount p26 read-only, `insmod sunstone_logdump.ko x_addr=0x7d2c0000
   x_size=0x40000`. Read the **rescue boot's preloader log** (first 0x1c000): RGU reset
   source, DDR reserve state, `PL_LOG_STORE: last pl log size / lk log size` (the failing
   boot's LK log length tells how far LK got; a good boot is 0xb462), and whether it copied
   the last log to expdb. Then look for leftover failing-boot LK text past the end of the
   rescue boot's LK log, read expdb, and snapshot SRAM 0x11d000.
5. Restore v2-C (`/root/lab/boot-v2C.img`, `095b6fea…`), readback-verify, unmount p26.

## 4. SSH over WiFi and Claude Code on the tablet (2026-10-08)

* The tablet is on WiFi at <lan-ip> and `sshd` runs. Host key `~/.ssh/sunstone_ed25519`
  is in `authorized_keys` for `alarm` and `root`; `~/.ssh/config` has `ssh sunstone` (alarm) and
  `ssh sunstone-root`. Use SSH/scp instead of the ACM console whenever the desktop boot is up.
  The ACM console is still the only path in the rescue shell and on looping boots.
* Claude Code 2.1.294 (native, linux-arm64) installed for `alarm` with the official installer.
  `~/.local/bin/claude` now links to it; Omarchy's mise shim (mise is not installed) is kept as
  `claude.omarchy-mise-shim`. An Omarchy update may restore the shim. Guardrails for an
  on-tablet session: `/home/alarm/.claude/CLAUDE.md`. Not signed in yet.

## 5. RESULT 14:23-14:27: the v2-B loop is a reset **in LK** — the kernel never starts

p20 = v2-B (`2d2022ce…`, readback-verified), root synced and remounted ro (SysRq s,u), operator
long-press. Preloader every 18.66 s (14:23:49, 14:24:08, 14:24:27, 14:24:45, 14:25:04).
**Holding Vol-Down alone through a watchdog reset reaches the p21 rescue shell with DRAM kept**
(gadget at 14:25:26, 22 s after the 14:25:04 preloader, no extra preloader). The operator's
Power+Vol-Down came after that.

The rescue boot's preloader log (in `mdump` +0x8) says, about the failed boot:
```
[RGU] rst from: lk
[RGU] MODE: 0x25   STA: 0xE0000000   NONRST_REG: 0xA0000000   NONRST_REG2: 0x28002010
[RGU] parse g_rgu_status: 6 (0x6)
RAM_CONSOLE wdt status (0x6)=0x6
[DDR Reserve] ddr reserve mode enabled!
PL_LOG_STORE:log_to_emmc function flag 0x27!
PL_LOG_STORE:reboot_count 4, save_to_emmc 15.
RAM_CONSOLE detect abnormal boot wdt_status:0x6 ...
```
On the cold v2-C boot the same lines read `rst from: ?`, `g_rgu_status: 0`, `ddr reserve mode
not be enabled yet`. So **the watchdog reset happened while LK was the running stage**: LK
never jumped to the kernel. This settles §2.6 of the 10-06 checkpoint: **LK fails on our DT**
(a hang until the LK watchdog bites, ~15 s, which with preloader time gives the 18.7 s period),
not the kernel's head.S.

The failed boot's LK text itself was not recovered: the rescue LK rewrote `mdump` from +0x1c000
(711 lines to `jump to K64`) and only DRAM noise follows, so the failed LK log was no longer
than that. SRAM 0x11d000 shows counters (`0x6` wdt, `0x4` reboot count) but no decodable LK
stage. p20 restored to v2-C (`095b6fea…`, readback-verified), p26 unmounted.

### Next
1. **Bisect LK on the DT, now with a cheap oracle.** Each test boot either reaches the kernel
   or shows `rst from: lk`. Since the failure is in LK, `tools/lk-dt-check.py` is missing a
   rule: compare the good v2-C LK log (`docs/lab/lk-logs/lk-log-v2C-20261008.txt`) step list
   against LK's code paths that touch DT nodes our tree lacks or shapes differently (after
   `dtb_overlay`: memory node, SSPM reserved status, videolfb, PTP, masp atag, dsi panel index,
   dfd, mrdump_key/ddr_rsv, `mblock_create`, cmdline). Every one of those runs after
   `lk_dtb_init` and could spin on a missing node or property.
2. Hybrid bisection on hardware (vendor tree with pieces of ours) if the static diff is not
   conclusive.
3. Watchdog-reset rescue: hold Vol-Down alone while it loops; no long-press needed, DRAM kept.

## 6. Cause found in LK: no `/apusys_rv` in our DT -> ASSERT -> halt (static, verified)

From the disassembly of `lk-kaeru.img` (background agent, spot-checked against strings and logs):
`platform_load_apusys_rv` (0x5600e060), called from the load-images worker (0x5602b12c) right
after "load boot image" (~1.9 s, good log line `[LK_BOOT_APUSYS] platform_load_apusys_rv:
start`), runs on the **kernel** DT (`get_fdt()` = tags_addr, set in decap 0x560417c4). It
looks up `/apusys_rv`, then `/soc/apusys_rv`, and reads `status`. Node or status missing ->
"failed to find apusys_rv in dtb" -> `ASSERT at (platform/mt8188/apusys_rv.c:404)` (0x5600e15c)
-> panic -> LK halts until the watchdog. status != "okay" -> "apusys_rv is not ready yet",
return 0. The vendor base has `/apusys_rv@19001000` (disabled, dtbo3 sets okay). Our tree had
none; the dtbo's `apusys_rv` label resolves into the sink.

Every other DT-touching LK step that differs between the trees was checked and is non-fatal
(SSPM, /sleep, gauge, emicen/dramc, CCU, mddriver, dsi panel, mrdump, ssmr/zmc, firmware/android,
idme). Size is fine (merged 207 KB < 512 KiB).

Changes (host):
* `tools/lk-dt-check.py`: new rule (missing node or status = FAIL). It now refuses v2-B and v2-D
  and passes v2-C, matching hardware. `tools/test-lk-dt-check.py`: 12/12 still pass.
* `mt8188-amazon-sunstone.dts`: root `apusys_rv { status = "disabled"; };`, no label (so the
  dtbo cannot set it okay). Comment on the reservations corrected (v2-B died in LK, not kernel).
* **v2-G** = v2-D + that node, same kernel/ramdisk/cmdline (only header id and DTB differ):
  `linux/dtb-out/boot-v2G-apusys-p20.img` `26239cb3cbc84f93…`, checker PASS. Staged on the device
  as `/root/lab/boot-v2G.img`. **Not flashed.** Expected side effect: LK's VPU loader
  (0x5600f254) now runs and may add `/soc/vpu_core*` nodes and a vpu_binary mblock.

## 7. RESULT 15:07-15:20: v2-G gets past LK — **our kernel runs on our own DT**

p20 = v2-G (`26239cb3…`, readback-verified), root synced/ro, operator power-cycle. The first
cold attempt went to recovery (preloader: power-key boot, `RTC 32K mode setting wrong. Enter
first boot/recovery`, no Vol-Down reported). Next attempts: gadget 15:13:32 (dropped after
2.5 s, then a preloader 21 s later; pstore empty afterwards), then a stable gadget at 15:14:55.

Live on the console at 15:14:55: `compatible = "amazon,sunstone", "mediatek,mt8188"`,
`/sunstone-dtbo-sink` present, `androidboot.dtbo_idx=3`, p20's busybox initramfs. So **LK
accepted our DT and booted kernel #19 on it** (the apusys_rv fix, §6, is confirmed).

What failed: **eMMC** — `mtk-msdc 11230000.mmc: no support for card's volts`, `mmc0: error -22
whilst initialising MMC card` x4, so no `/dev/mmcblk0*`, and the initramfs dropped to its
shell after 45 s ("no candidate partition"). With no vmmc/vqmmc in the DT,
`mmc_regulator_get_supply()` succeeds with no supplies and `ocr_avail` stays 0 (#19's "using
bootloader rails" fallback only runs when the lookup *fails*). Other errors: the
power-controller probe fails at `power-domain@0` (MFG0, "failed to get power supply": mainline
needs `domain-supply`, geralt uses MT6359 vproc2), mtk-socinfo -ENOENT, `g_serial` already
registered (harmless), `Kernel image misaligned at boot` (firmware bug note).

**v2-H** = v2-G + fixed-regulator stand-ins for the eMMC rails (`regulator-emmc-vmmc` 3.0 V
"vemc-lk", `regulator-emmc-vqmmc` 1.8 V "vufs-lk", both always-on/boot-on) wired to `&mmc0`.
`linux/dtb-out/boot-v2H-emmcreg-p20.img` `ca3a329c…`, checker PASS, kernel/ramdisk pages identical
to v2-G. Pieces for on-device assembly: `v2h.hdr` (`c8602675…`) + p20 pages 1..3822 + `v2h.dtbpad`
(`38d2f4e7…`). The power-controller supply is left for a later step (nothing in stage 2 uses a
power domain).

## 8. RESULT 15:32-15:37: **v2-H boots Arch to systemd on our own DT** (milestone)

p20 = v2-H (`ca3a329c…`), assembled in the p21 rescue shell from `v2h.hdr` + p20 pages 1..3822
+ `v2h.dtbpad`, sha-verified before and after the write. Operator power-cycle (Power only).
Gadget at 15:32:57 (22 s after the preloader), console getty answered at ~2 min uptime:
* DT `amazon,sunstone mediatek,mt8188`; PID 1 `systemd`; `/` = `/dev/mmcblk0p26`.
* **eMMC: HS200, 192 MHz actual, vdd 3.0–3.1 V (the fixed stand-in), 1.80 V signalling**;
  `mmcblk0: mmc0:0001 DA4064 58.2 GiB`, all 26 partitions.
* `systemctl is-system-running`: `starting` at 134 s. Failed units:
  - `systemd-modules-load`: `modules-load.d` still loads the vendor-DT modules
    (`panfrost_sunstone`, `lvts_thermal` load; `sunstone_gpu_fix` fails EINVAL: its overlay
    targets vendor nodes). The 10-06 `ConditionFirmware` drop-ins gate units only, not
    `modules-load.d`. Next: gate these modules too (move them to a unit with the same
    condition, or make each module check the root compatible).
  - `systemd-networkd-wait-online`: expected (no WiFi in stage 2).
  - `ufw` ("Problem running /etc/ufw/user.rules"), `cups.socket`/`cups.path` (start-limit-hit):
    not yet compared with a v2-C boot.
* No display (not in the stage-2 DT); console only.

Stage 2 of docs/DTB-PORT.md (console + rootfs on our own DT) is reached. Next stages: gate the
vendor-DT modules; PMIC (MT6359 via pwrap) to replace the fixed eMMC stand-ins and give MFG0 its
domain-supply; then display, touch, WiFi, GPU on our DT.

## 9. Stage work after v2-H (2026-10-08 afternoon)

* **Module gating:** `sunstone-vendor-dt-modules.service` (source `linux/sunstone-rootfs/`) loads
  `sunstone_gpu_fix panfrost_sunstone mtk_devinfo_nvmem lvts_thermal` only on the vendor DT;
  `/etc/modules-load.d/sunstone-gpu.conf` renamed `.disabled`. Verified skipped on our DT.
* **Deploy loop:** `tools/stage-v2-dtb.sh NAME` (reproduces v2-H byte for byte) and
  `docs/lab/deploy-v2-p20.sh NAME [--write]` (console: pushes only header + DTB pages). With
  WiFi up, scp the whole image instead.
* **v2-I = v2-H + WiFi** (`268e0f02…`): mmc2 + pwrseq (GPIO71) + fixed 3.3/1.8 V stand-ins,
  vendor pins. Result 16:00: **WiFi up on our DT** — `mmc2: new UHS-I speed SDR104 SDIO card`,
  mt7921s firmware loads after three initramfs ENOENT retries (the firmware is only under
  `/usr/lib/firmware/mediatek/` on p26; add it to the initramfs to remove the race), wlan0
  <lan-ip>, HE-MCS 11 286.7 Mbit/s, -36 dBm. **SSH works again.** SDIO actual clock
  104 MHz (LK's parent kept; MSDCPLL_D2 = 192 MHz is a follow-up). Failed units: only cups and
  ufw (both pre-existing). Warnings: `WARNING drivers/base/core.c:1464
  device_links_driver_bound` while pwrseq-simple binds (devlink area of patch 0036), and the known
  udevadm `kobject_uevent_env` oops at ~16 s (ROADMAP).
* **Thermal research:** mainline LVTS calibration is right for this unit. The efuse at 0x1ac
  reads `cb f1 c7 03 1f 0b 00 13 … 0b 00 b0 88` (checked live), the same stream Amazon reads at
  devinfo 0x1bc (a different address space: the preloader's atag copy). DTB-PORT §2.6 and the
  old board comment were wrong. The vendor-DT sunstone LVTS module read ~5 °C low (golden 50
  instead of 60) and its zone ids were off by one.
* **PMIC research:** the chip is MT6359P (0x5930). The 09-16 "write-protected VRF18" test used
  non-P register addresses; the empty-constraint finding stands (vendor container named
  `mt6359regulator`). Plan: stage A describes only vemc/vufs (always-on, no voltages) and names
  vproc1/vproc2/vsram_others; stage B pins voltages from the stage-A read-back and switches eMMC
  and the MFG0/MFG1/CAM_VCORE domain supplies.
* **v2-J = v2-I + thermal + PMIC stage A** (`ef18a6df…`), critical trips retyped "hot" for the
  first thermal boot only (no kernel overheat protection that boot; restore after). Staged as
  `/root/lab/boot-v2J.img`.

## 10. RESULT 16:07: v2-J (thermal + PMIC stage A) works; udevadm oops root-caused

* **Thermal:** 14 zones, 35.6–39.6 °C idle, `golden temp=60` — but only after a manual
  `modprobe lvts_thermal`: udev coldplug did not autoload it (see the oops below). Log noise:
  `error -EINVAL: invalid resource (null)` from the sunstone patch's optional second window
  (`devm_platform_get_and_ioremap_resource(pdev, 1)`; should be the optional variant).
* **PMIC stage A:** `10024000.pwrap` bound, 50 regulators, no errors (only `mt6359-accdet:
  Failed to locate of_node`). Read-back: vemc on 3.000 V, vufs on 1.800 V, vproc2 on 0.750 V,
  vsram_others on 0.850 V, vproc1 off (0.750 V set); VRF18 on 1.8 V, VAUX18 on 1.8 V, VCN18 on
  1.8 V, VUSB on 3.0 V, VCN33_1/2 "disabled" (WiFi runs on the per-function enables), VGPU11
  on 0.725 V, VCORE on 1.0 V.
* **udevadm oops (ROADMAP item) root cause:** fault at `kobject_uevent_env+0x48`
  (`ldr x22,[x3,#32]` with x3 = kobj = NULL) via `uevent_store` ← `drv_attr_store`: a driver's
  `uevent` with `drv->p == NULL`. #19's `sunstone_udc_kick()` (sunstone-led.c) calls
  `sunstone_gserial_reprobe()` → `usb_composite_probe(&gserial_driver)` a second time.
  `usb_composite_probe` struct-copies the composite template over `gadget_driver`, which wipes
  the already-registered `driver.p`; `driver_register` then refuses the duplicate (-EBUSY,
  "Driver 'g_serial' is already registered"). The registered g_serial driver is left with
  `p == NULL`, and `udevadm trigger` writing its uevent oopses, ending coldplug early — which
  is why modules such as lvts_thermal never autoload. Mainline's UDC core binds a pending gadget
  driver itself when the UDC registers, so the reprobe is not needed. Fix = kernel #20 (drop the
  reprobe, or make it a no-op when `gserial_driver.gadget_driver.driver.p` is set).
* **v2-K = PMIC stage B + criticals restored** (`9b608dbd…`, 15745024 B, PASS): eMMC on
  VEMC 3.0 V / VUFS 1.8 V (min == max = read-back), stand-ins removed; mfg0/mfg1/cam_vcore
  domain supplies; VCN18 always-on; the 14 critical trips are back (critical 14 / hot 14 /
  passive 14 under /thermal-zones). Staged as `/root/lab/boot-v2K.img`.

## 11. Kernel: #19 reproduced, #20a built (not flashed)

* **#19 is reproducible.** `~/AI/_k20/src` = `_wifi-scratch/verify` + the three
  `sunstone-{led,splash,kmsg-cache}.c` from `linux/upstream/drivers/firmware/`. Rebuilt with
  #19's pinned metadata: all 4366 objects byte-identical to `_wifi-build2` except
  `init/version.o` (#19's was stale with an empty build number in its banner, +0x20 shift of
  .rodata), `usr/initramfs_data.o` and `vmlinux.o`. Repo: `linux/kernel-19/` (tree patch vs
  v7.2.3, applies cleanly; `.config`).
* **sunstone-wdt** (from sunstone-led.c) spins CPU1 at 99.9 % for the whole uptime on every #19
  boot (vendor DT too): constant battery/thermal cost.
* **#20a** (`linux/kernel-20/`): sunstone-led dropped, g_serial reprobe guarded. Image
  `c7a78c10…`, vermagic unchanged. DT: `lcm-enable-hog` (GPIO25 low) replaces the MMIO yank.
* `tools/mk-boot-v2.py --kernel`, `tools/stage-v2-dtb.sh NAME [Image.gz]`.
* **v2-L** = v2-K's DT + GPIO25 hog + kernel #20a (`d80b8ae5…`, PASS), staged as
  `/root/lab/boot-v2L.img`. v2-K (`9b608dbd…`, DT only, #19) also staged; neither flashed.

## 12. RESULT 16:28: v2-L (kernel #20a + PMIC stage B + GPIO25 hog) — new baseline

p20 = v2-L (`d80b8ae5…`). Preloader 16:27:52 → kernel gadget 16:27:59.8 (7.5 s; was 22 s with
#19's busy-wait). SSH at 1 min uptime.
* `#20 SMP PREEMPT Thu Oct  8 20:21:20 UTC 2026`. No Oops in dmesg; no `sunstone-wdt` thread;
  load average 0.30 (was ~1.0); CPUs 98.9 % idle.
* **udev coldplug completes:** `lvts_thermal` autoloads; 14 zones 35–39 °C. Criticals active.
* **eMMC on MT6359P VEMC/VUFS:** HS200, vdd 3.0 V.
* `mtk-wdt` at 0.095 s: "Watchdog enabled (timeout=31 sec)"; the watchdog core pets it.
* `gpio-25 (lcm-enable) out lo` (hog).
* Power controller: MFG0/MFG1 supplies resolve; probe now fails at `power-domain@15` (VPPSYS0,
  -ENOENT: its clock controller is disabled in the board file) — display stage.
* Failed units: cups, ufw (pre-existing; kernel config / rootfs).

Rollback images on the device: `/root/lab/boot-v2{C,G,J,K,L}.img`.

## 13. Charger bus, display plan, staged images (not flashed)

* User power-cycled at 16:43 (preloader: `rst from: lk`, rgu 2, powerkey 448 ms) — not the
  watchdog. Seen in the previous boot's journal: `Timed out waiting for device /dev/zram0`.
* **Charger (step 1):** `&i2c1` (11e00000, vendor pins GPIO57/58, RSEL_011, 400 kHz), alias
  i2c1, no device nodes (mainline rt9467-charger resets the chip at probe → would drop LK's
  ICHG/CV; it also toggles BC1.2 on the gadget's D+/D-). `sunstone-usb-power.sh` rewritten
  (bus by controller address, chip-ID check, reg 0x03 only) and installed; its vendor-DT gate
  removed (old drop-in in `/root/lab/disabled-dropins/`); logs SKIP on v2-L as expected.
* **Initramfs:** `linux/initramfs/lib/firmware/mediatek/` symlinks for the MT7902 firmware;
  `tools/build-initramfs.sh` → `linux/initramfs-20.cpio.gz` (`1b3b0ed1…`).
* **Display/touch plan** (research): `docs/lab/display-plan/` (D2 DSI+panel+backlight, D2x no-IOMMU
  fallback, D3 touch, D4 GCE, NOTES.md). D1 = every clock provider the power-domain tree uses +
  vdo/vpp SMI, larb0/1, vdo/vpp IOMMU (today's power-controller failure is -ENOENT from the
  disabled vppsys0 clock provider). Key risks: IOMMU SMC never run on this unit; first Linux
  power-on of VPPSYS1/VDOSYS1/ADSP; LK's non-fatal dsi panel index step.
* **Staged:** v2-M = v2-L + i2c1 + initramfs-20 (`e64676fb…`); **v2-N = v2-M + D1**
  (`dda49541…`). Neither flashed.

## 14. RESULT 16:55: v2-N (i2c1 + D1 + initramfs-20) — D1 and charger work; firmware symlinks reverted

* **D1:** power controller probed (all domains registered; four "default off power domain has
  been ON" notices for domains LK left on). Both IOMMUs bound their larbs. Both mediatek-drm
  instances stop at "Failed to find disp-mutex node" (expected). No oops.
* **Charger:** `/dev/i2c-1 IAICR reg 0x03: 0x22 -> 0xea (limit 3000 mA, was 500 mA)`,
  CHG_STAT 0x60 charging, PWR_RDY=1, ICHG reg 0x10 untouched.
* **Firmware symlinks were a mistake:** the initramfs `lib/firmware/*MT7902*` are older vendor
  builds (WM 20240524) than the rootfs `linux-firmware-mediatek 20260622` ones (20251212). With
  the symlinks mt7921s loaded the old firmware at 0.39 s, timed out at 6.1 s, reset and loaded
  the packaged one at 7.2 s. Reverted: `linux/initramfs/` matches `linux/initramfs.cpio.gz`
  again; the three ENOENT retries (ending on the packaged firmware) are the correct behaviour.
  Next image uses the original ramdisk.

## 15. D2 staged: v2-O (display pipeline + panel + backlight), panel_sunstone module

* **panel_sunstone** (`linux/sunstone-mods/panel_sunstone/`, 779 lines; .ko `3a09c1b3…`):
  DT-described DSI panel driver for "amazon,sunstone-nt36523n-inx" (variant 0,
  nt36523n_tg_inx: 339-write init table byte-identical to panel_pwr_nt36523b's; 1200x2000
  @167.112 MHz, 4 lanes RGB888 burst video, continuous clock). Regulators pp1800/avdd/avee,
  gpios enable/reset, per-write retry x3 + one full power-cycle retry for the cold-boot -62,
  clean unprepare (DPMS-capable), rotation 270 → LEFT_UP. Builds W=1 clean, checkpatch strict
  clean. Installed on p26 in `/lib/modules/7.2.3-dirty/extra/` + depmod (alias present).
* **Config trap:** BACKLIGHT_CLASS_DEVICE=m with DRM=y makes `drm_panel_of_backlight()` an
  empty stub; the driver looks up the lp855x device itself. Durable fix: BACKLIGHT_CLASS_DEVICE=y
  (next kernel config change).
* **v2-O** = v2-N's DT + D2 (34 display nodes on incl. vdosys1/ethdr/mutex1/larb2/3, DSI0 +
  mipi_tx, panel node, lcm_avdd/avee GPIO switches, LP8556 on i2c3 via lp855x + disp_pwm0, VRF18
  always-on; GPIO25 hog removed), kernel #20a, original initramfs: `5c767e8a…`, PASS; statuses
  match the research build. Staged `/root/lab/boot-v2O.img`.
* Known gaps: lp855x does not write LP8556 reg 0x16 (vendor 0x0f, LED strings) — first suspect
  if the backlight misbehaves; the desktop session units are still gated off on our DT, so a
  working D2 shows the fbcon console on the glass, not Hyprland.

## 16. RESULT 17:12: v2-O lights the panel, picture is noise → IOMMU SMC unsupported; v2-P staged

v2-O (`5c767e8a…`): `card0` with DSI-1 `connected`, `fb0 mediatekdrmfb` (fbcon 150x125),
panel_sunstone + lp855x + pwm_mtk_disp loaded, `lcd-backlight` registered; the operator saw the
display come on **with noise**. Cause: `mtk-smi-larb 1c02{2,3}000/1c10{2,3}000.smi: Enable iommu
fail, ret -1` — Amazon's TF-A does not implement MTK_SIP_KERNEL_IOMMU_CONTROL, so the larbs stay
in bypass while the DMA engines use IOVAs → scan-out of garbage. Warnings: `mtk_crtc.c:861`
(`drm_crtc_vblank_get` failed in atomic_begin, at fbcon init) and the known devlink one.
**v2-P** = v2-O with D2x: vdo/vpp IOMMU disabled, `iommus` deleted from ovl0, rdma0,
vdo1_rdma0-7, ethdr0 (physical/CMA scan-out as on the vendor DT; cma=64M on the cmdline).
`845fdc01…`, PASS, staged `/root/lab/boot-v2P.img`.

## 17. RESULT 17:17: **v2-P — text console on the glass from our own DT**

v2-P (`845fdc01…`): operator confirmed text on the screen. No oops, no IOMMU errors, no
`mtk_crtc.c:861` warning this time; CMA pools 116 + 80 + 64 MiB (266 MB total, 255 MB free
after fbcon). Display chain on our DT: mainline mediatek-drm (vdosys0 + vdosys1), DSI0 + mipi_tx,
panel_sunstone, lp855x + pwm-mtk-disp (backlight 128/255), fbcon 150x125, physical scan-out.
Desktop blocker: no render node (GPU off) → GPU stage next (research running). Hyprland session
script is DT-agnostic; only its 05-vendor-dt-only drop-in gates it.

**v2-Q** = v2-P + D3 touch (`&i2c0` + `hid-over-i2c` @0x01, IRQ GPIO6 level-low, VRF18, `panel`
follower; no reset line — GPIO5 belongs to the panel): `47c31d30…`, PASS, staged
`/root/lab/boot-v2Q.img`.

## 18. RESULT 17:22: v2-Q — **native multitouch on our own DT**

v2-Q (`47c31d30…`): `input: hid-over-i2c 0603:6E0C Touchscreen` at 3.66 s on the first boot
(panel follower; no rebind service, no gpio-shared-proxy, no reset line), hid-multitouch bound
(`failed to fetch feature 3/10`, as on the vendor DT — harmless). event0 abs caps include
ABS_MT_SLOT/TRACKING_ID/POSITION_X/Y/TOUCH_MAJOR/MINOR/ORIENTATION/PRESSURE, INPUT_PROP_DIRECT.
60 s operator test: slots 0 and 1 (two fingers), 12 tracking ids, X 64–1175, Y 192–1952 (panel
1200x2000 portrait, ~1:1), BTN_TOUCH 18, IRQ count 3266 ≈ 3265 SYN reports. The 09-27
"neither protocol A nor B / no Contact Count" conclusion was a decoder-script bug:
`sunstone_mt_fix`, `sunstone-cursor-sync` and `panel-pwr-rebind` are not needed on our DT.
Remaining for the desktop: GPU (render node) — research running.

## 19. GPU stage staged (v2-R); desktop prep; notification card

* **GPU research** (`docs/lab/display-plan/GPU-NOTES.md`): describe the GPU as mainline describes
  MT8370 (same die, one GPU core fused off): `mediatek,mt8370-mali`, power-domains MFG2/MFG3
  (core0/core1), mali-supply vproc2, `&mfgcfg` on, own OPP table with one point 390 MHz @ 750 mV
  (the rail's current voltage → no write; -EPERM if it ever differs), speed-bin nvmem dropped.
  vproc2 and vsram_others get regulator-always-on (a named node still carries on/off permission:
  of_regulator.c; corrects the PMIC notes). **MFG4 is the fused core**: its -110 was the
  09-22 "redundant device_link_add" (genpd:2), so the vendor-DT shim always ran two cores.
  Upstream bug noted: the stock mt8188 OPP table has duplicate 915 MHz entries for speed bins
  4/5 (-EEXIST). #20a's panfrost hunks still hold the domains on and call
  sunstone_kmsg_dump_now() (256 KiB to the cache partition per probe) — revert in #21.
* **v2-R** = v2-Q + GPU (`89483e6b…`, PASS), staged `/root/lab/boot-v2R.img`.
* `/etc/modprobe.d/sunstone-own-dt.conf` blacklists panfrost_sunstone, sunstone_gpu_fix,
  sunstone_mt_fix, panel_pwr_nt36523b (alias autoload only; the vendor-DT unit's explicit
  modprobe still works).
* `sunstone-session.service` un-gated (drop-in in `/root/lab/disabled-dropins/`): Hyprland as
  alarm should start on our DT once a render node exists.
* **Notification card** (`tools/omarchy-arm/shell/plugins/notifications/components/
  NotificationCard.qml`, uncommitted; installed `2dc3ec84…`, September's version kept as
  `/root/lab/NotificationCard.qml.sept`): TapHandler (tap = default action, right click = close) +
  horizontal DragHandler (swipe right > 30 % width or flick > 1200 px/s dismisses, else springs
  back; Translate + fade; countdown paused while swiping), replacing the full-card MouseArea.

## 20. RESULT 17:36: **v2-R — Omarchy desktop on the GPU on our own DT; swipe-to-dismiss works**

v2-R (`89483e6b…`): panfrost on stock driver data (`mediatek,mt8370-mali`): `mali-g57 id 0x9093`,
`shader_present=0x5` (2 cores), `clock rate = 390000000`, `[drm] Initialized panfrost 1.6.0`,
devfreq 390 MHz; genpd mfg0-3 on, mfg4 off. `/dev/dri/{card0,card1,renderD128}`. Hyprland (alarm,
via sunstone-session) on DSI-1 1200x2000@60, transform 1; touch listed as a Touch Device
(`hid-over-i2c-0603:6e0c`). (#20a's panfrost hunks still print "sunstone: powered stock PD … /
kmsg dump" — revert in #21.)
* **WiFi race:** with #20a (no busy-wait) mt7921s probes at ~1.2 s in the initramfs and can miss the
  packaged firmware → "hardware init failed", no wlan0, wpa_supplicant@wlan0 gives up. Fixed by hand
  (unbind/bind + restart wpa_supplicant). Stop-gap `sunstone-wifi-retry.service` installed (skips
  when wlan0 exists). Durable fix: MT7921S=m in #21.
* **Touch rotation:** native touch arrives in the panel's portrait frame; Hyprland's
  `input:touchdevice:transform` was 0 → taps landed on the background (double-tap opened the
  wallpaper selector). Set transform 1 + output DSI-1 in `/home/alarm/.config/hypr/input.lua`
  (originals in `/root/lab/hypr-*.lua.orig`); monitors.lua comment updated.
* **Operator: swiping a notification right now dismisses it** (new NotificationCard.qml).

## 21. Kernel #21 staged (v2-S)

Operator: tapping a notification opens the right window; swipe right dismisses it.
#21 (`linux/kernel-21/`): panfrost reverted to stock v7.2.3; MT7921S and the mt76 stack as modules
(installed on p26, modules.builtin replaced, old kept as `.k19`). v2-S = v2-R's DT + #21
(`dc0460c4…`, PASS), staged `/root/lab/boot-v2S.img`. Expected: wlan0 from the module with the
packaged firmware (no ENOENT race), no "sunstone: powered stock PD" lines, GPU may power-gate.

## 22. RESULT 17:54: **v2-S (kernel #21) — new baseline**

`#21`: mt7921s loads as a module at 3.3 s with the packaged firmware (WM 20251212), no ENOENT, no
"hardware init failed"; `sunstone-wifi-retry` skipped (wlan0 present); SSH at 1 min. Stock
panfrost (no "sunstone:" lines): mali-g57 2 cores, 390 MHz. Hyprland up on renderD128. No oops.

**State of the port on our own DT (p20 = v2-S `dc0460c4…`):** LK boots our DT (apusys_rv),
kernel #21; eMMC HS200 on MT6359P VEMC/VUFS; WiFi (MT7902 SDIO, SDR104); USB gadget console;
watchdog (mtk-wdt); LVTS thermal (14 zones, criticals active); PMIC (pwrap + named rails);
charger input limit 3 A (userspace, reg 0x03 only); multimedia power domains; display (DSI +
panel_sunstone + lp855x backlight, no IOMMU, physical scan-out); native multitouch (i2c-hid panel
follower); GPU (panfrost, MT8370 description, 390 MHz fixed); Omarchy/Hyprland desktop with touch
transform 1; notification tap-to-open and swipe-to-dismiss.

Open items: GPU DVFS (speed bin, 390–880 MHz OPPs, vproc2 range); SDIO 192 MHz clock; battery
status in the OS (sunstone_battery from the RT9467 ADC); audio, camera, sensors, Bluetooth,
suspend; LP8556 reg 0x16; DPMS off/on test; nf_tables (ufw) and cups; retire the remaining
vendor-DT kernel patches (0038/0039/0048/0049, devlink 0036 warning) and out-of-tree modules; remove
`sunstone-wifi-retry` after a few clean boots; p26 fsck; a shareable image.

## 23. Battery status in the OS: sunstone_battery

`linux/sunstone-mods/sunstone_battery/` (W=1 clean, checkpatch strict 0/0/0): i2c driver for
"amazon,sunstone-rt9467-monitor" (and i2c id "sunstone-battery") at the RT9467 (i2c1 0x5b).
Polls every 10 s: CHG_STAT (0x42), PWR_RDY (0x50), ADC VBAT/VSYS/VBUS/IBUS/IBAT (0x11 start,
0x44/0x45 data; scales as rt9467-charger.c). Registers `usb` (online, voltage, current, writable
input_current_limit = IAICR only, re-applied if the chip loses it) and `battery` (status, voltage,
charge current, capacity estimate from a 4.35 V OCV table with charge-current correction,
smoothing and direction clamp, capacity level). Never resets the chip, never writes ICHG/CV/BC1.2.
Live test 21:59 (bound with new_device, no reboot): VBAT 4.335 V, Charging, IBAT 31.5 mA (CV
taper), capacity 100 %; usb online 4.875 V 900 mA, limit 3.0 A. upower: battery_battery 100 %
charging, line_power_usb; DisplayDevice icon battery-full-charging-symbolic.
Persisting: DT node `charger-monitor@5b` in &i2c1 → **v2-T** = v2-S + node (`fd4e1edc…`, PASS),
staged `/root/lab/boot-v2T.img`; module installed in `/lib/modules/7.2.3-dirty/extra/` + depmod.
With the driver bound, `sunstone-usb-power.sh` sets the limit through input_current_limit.
Limits: capacity is a voltage estimate (no discharge current measured); a real gauge (MT6359P) is
the follow-up.

## 24. RESULT 18:08: v2-T — battery status persists (new baseline)

v2-T (`fd4e1edc…`): `sunstone-battery 1-005b: RT9467 (id 0x94): VBAT 4290 mV, USB present,
capacity ~97%` at 3.4 s (bound from the DT node); `sunstone-usb-power` at ~93 s: "input_current_limit
via driver: 500000 -> 3000000 uA"; upower DisplayDevice 98 % charging. Desktop, WiFi, no oops.
Note: the 3 A limit lands only when multi-user.target is reached (~90 s); the unit could be ordered
earlier (it only needs the driver or the bus).

## 25. Usability: scale, on-screen keyboard with tablet keys

Operator: the battery icon was there but everything was tiny (bar ~16 px at scale 1.25 on the
~216 ppi panel). Monitor scale → 1.6 (logical 1250x750). squeekboard (already installed) runs in
the session; it cannot hold Super, so a top row of tablet keys sends F13-F19, bound in
`sunstone-tablet.lua` to Omarchy's actions; landscape uses the `_wide` layout (squeekboard looks
for `us_wide.yaml`). Bar gets a keyboard toggle (command module). Details and files:
`linux/sunstone-rootfs/README.md`. Seen in the screenshot: the network widget shows WiFi as
disconnected although wlan0 is up (quickshell "Network will not work. Could not find an available
backend" — it wants NetworkManager; this rootfs uses systemd-networkd + wpa_supplicant).
* Follow-up: the on-screen tablet row (F13-F19) did nothing — Hyprland skips keybinds from the
  input method's virtual keyboard (squeekboard is the IME; wtype -k F14 did not fire either).
  Replaced by bar buttons (Apps / Full screen / Close / Keyboard) via `sunstone-tablet` and
  `sunstone-osk`; dispatchers through `hyprctl eval 'hl.dispatch(...)'`. Operator: works.
  Size: scale 2 + `omarchy-display-text-size 16`; command-module `fontSize` 20.

## 26. NetworkManager; idle trap

* WiFi icon showed "disconnected": the Omarchy network widget (Quickshell.Networking) only has a
  NetworkManager backend. Switched wlan0 to NetworkManager 1.58.1 (`sunstone-nm-switch`, first
  attempt rolled back automatically because `/etc/NetworkManager/system-connections` did not
  exist; second OK, same address <lan-ip>). Stopping the leftover systemd-networkd later
  removed the IPv4 address → restored with `nmcli connection up home-wifi` over the console. The bar
  now shows WiFi connected. WiFi power save was already off (omarchy-wifi-powersave.conf).
* Operator: "session logged out then went dark, power button no go". Hyprland was alive: Omarchy's
  idle cycle (screensaver 150 s, lock 300 s, DPMS) ran. Nothing on the device can wake it yet —
  the PMIC power key is not described, and DPMS-off fully powers the panel down, taking the
  touch controller (same TDDI chip and reset) with it. Display re-enabled via hyprctl dpms;
  the session was locked (no IPC unlock), so the session was restarted. "Stay awake" is on
  until the power key (mt6359-keys) and a touch/power wake path exist — next roadmap items.
* Operator asked about an "update system" notification: told not to run it (matched Hyprland
  stack, files installed into /usr/share/omarchy, custom kernel); a previewed update is a
  separate task.

## 27. Power key (v2-U staged)

`keys` under the PMIC: `mediatek,mt6359-keys` with Fire OS's own values (vendor `pmic_key`:
long-press-mode 1, power-off-time-sec 2; power_key KEY_POWER wakeup-source, home_key 114
KEY_VOLUMEDOWN). Why the properties matter: mtk-pmic-keys always rewrites TOP_RST_MISC's
long-press bits; with no `mediatek,long-press-mode` it uses LP_DISABLE and clears the reset
enables, which would remove the forced long-press power-cycle. Preloader value 0x225 (bit 5
HOMEKEY_RST, DU = 2); after the driver: PWRKEY_RST set, HOMEKEY_RST clear, DU = 2 (Fire OS's
production setting). Children in DTB order: power-key first (index 0). Userspace: logind ignores
the power key (10-ignore-power-button.conf, and the session script stops logind); Hyprland wakes
DPMS on key press and Omarchy binds XF86PowerOff to the system menu (also when locked).
v2-U = v2-T + keys (`d3f23713…`, PASS), staged `/root/lab/boot-v2U.img`.

## 27b. Apps: session, dependencies, Chromium, on-screen keyboard (2026-10-09)

Apps menu launches did nothing: `uwsm-app` needs alarm's user manager, which never ran because
logind was masked (September seatd workaround). Moved the desktop to logind + tty1 autologin +
`uwsm start` (Omarchy's own path), after installing the missing `python-pyxdg` (uwsm crashed on
import). Then most apps still failed: ~140 packages had missing dependencies; installed the
upgrade-free, still-downloadable subset (172 packages). Chromium: first-run window off-screen
(`--no-first-run`), IME flags; squeekboard auto-show needed `screen-keyboard-enabled` and fcitx5
out of the input-method slot. Square single-window layout off; bar "full" button = maximize.
Operator: Chromium works, keyboard pops up in text fields. Details: linux/sunstone-rootfs/README.md.
Still pending: v2-U (power key) flash; a full, previewed system update for the held-back packages.

## 28. RESULT: v2-U power key — power menu, clean reboot, unattended return to the desktop

v2-U (`d3f23713…`): `input: mtk-pmic-keys` (input0). First boot came up without a desktop:
`getty@tty1.service` was disabled on this rootfs (the switch script had started it by hand) -
enabled it. Operator: a short press on Power opens Omarchy's power menu; choosing Reboot did a
clean systemd reboot ("Reached target System Reboot", systemd-shutdown synced, mtk-wdt armed with a
10 min timeout) and the tablet came back to the desktop unattended (tty1 autologin → uwsm →
Hyprland). Preloader on that boot: `rst from: lk`, rgu 2, `powerkey:0` (not a long-press reset),
`[PMIC]TOP_RST_MISC[0x14A]=0x204`. Reboot from the menu now works; Suspend is untested (no resume
path yet). "Stay awake" is still on: the Omarchy lock screen needs the on-screen keyboard to take
the password, which is not verified yet.

## 29. ttfx ported; screensaver and screen timeouts (2026-10-09)

ttfx (omacom/ttfx v0.5.0, MIT) cross-built as a static aarch64 musl binary and packaged; its full
test suite (45 tests incl. goldens) passes on the tablet. Omarchy screensaver: font sized to fit
(197-column art → 6pt on 1000x600 logical), tap to exit, no on-screen keyboard flash. Idle service:
`displayOff` (DPMS) timeout, "never", live re-arm; `omarchy-idle-set` + Setup → Screen timeouts.
Verified a 15 s/30 s cycle (screensaver → DPMS off, no lock) and Power-key wake. Settings:
screensaver 2 min, display off 5 min, no lock. Details: linux/sunstone-rootfs/README.md.

## 30. System update; root filesystem check in the initramfs (v2-V, v2-W) (2026-10-09)

Full `pacman -Syu` after a rootfs backup (backup/sunstone-20261009/, 4.27 GB zstd, `zstd -t` OK):
206 upgrades, EXIT=0, then the 8 previously 404'd deps (`pacman -Dk` clean). Fixed on the way:
pacman keyring had no master key (`pacman-key --init` + populate), /usr/lib/systemd/user,
/usr/lib/environment.d, /usr/lib/systemd/system-sleep were 775 (now 755). Our 7.2.3-dirty
modules untouched; the stock linux 7.2.9 package installed but unused (we boot p20).

p26 had never been checked (systemd-fsck-root needs a ro root; our initramfs mounts rw): "not
clean with errors", 526 errors, ext4 bitmap complaints in dmesg. The initramfs now carries the
rootfs's e2fsck (+ libs in /usr/lib, ld.so in /lib; etc/e2fsck.conf broken_system_clock, the
initramfs date is 1970) and runs `e2fsck -p` before mounting; report -> /var/log/sunstone-fsck.log;
exit >= 4 is logged and the boot continues. One-shot full repair: create /etc/sunstone-fsck-repair
on the rootfs, reboot -> `e2fsck -fy`, marker removed if exit < 4.
- v2-V (`0250aa19…`): preen fixed orphans, stopped on 8 inodes with multiply-claimed blocks
  (7 old journal~ files + wtmp): exit 4, booted normally.
- v2-W (`fdc9015d…`, = v2-V + repair marker): marker set, reboot: blocks cloned, bitmaps and
  counts fixed, one orphan to /lost+found (#2893249, 13.9 MB data from Sep 28), exit 1, marker
  removed, no EXT4 errors on the next boot. p20 = v2-W.
Bar: workspace numbers white (empty 0.75, occupied 0.9, focused 1.0), omarchy-arm Workspaces.qml.

## 31. Kernel #22 (netfilter) = v2-X; firewall on; bar and keyboard tweaks (2026-10-09)

ufw.service failed every boot: #21 had `CONFIG_NETFILTER` off ("iptables: Failed to initialize
nft: Protocol not supported"). Kernel #22 = #21 + Arch Linux ARM's netfilter selection
(linux/kernel-22/), release `7.2.3-sunstone22-dirty` with its own module tree (netfilter changes
core net structs, so #19/#21's shared 7.2.3-dirty tree is left alone); panel_sunstone and
sunstone_battery rebuilt into extra/. Before the flash ufw had DROP input and no rules, which
would have cut SSH: added allow tcp/22 from 192.168/16, 10/8, 172.16/12, fe80::/10, fd00::/8
(user.rules / user6.rules, originals in /root/lab/ufw-user*.rules.orig). v2-X (`8df2d47b…`) =
v2-W with kernel #22: desktop, WiFi, GPU, panel, battery OK; ufw active with the SSH rules.
Fallback /root/lab/boot-v2W.img (#21).
Bar: Apps button removed (the Omarchy menu at the far left is the launcher; shell.json on the
tablet). Bar `transparent: true` was set on the tablet by the operator, kept.
Keyboard: see-through squeekboard (GTK user CSS + a squeekboard-only theme via GTK_THEME, see
linux/sunstone-rootfs/README.md). A fully transparent window background rendered solid dark; a
20% tint works.

## 32. On-screen keyboard: overlay mode (squeekboard-sunstone), style setting (2026-10-09)

Stock squeekboard hard-codes its layer-shell exclusive zone (= keyboard height, src/panel.c), so
apps always end above it. `packaging/squeekboard-sunstone/`: Arch's 1.43.1-6 PKGBUILD for aarch64
+ 0100-panel-SQUEEKBOARD_OVERLAY.patch (zone 0 when SQUEEKBOARD_OVERLAY is set and not "0"),
packaged as squeekboard-sunstone (provides/conflicts squeekboard, so repo updates do not replace
it; rebuild when the repo version moves). Built natively on the tablet (makepkg, no LTO, 2 jobs:
3.6 GB RAM, no swap; makedeps glib2-devel/meson/rust kept as deps for rebuilds) and installed.
`sunstone-osk start` (the session launch line) generates the CSS and runs squeekboard with
GTK_THEME=Sunstone-OSK:dark and SQUEEKBOARD_OVERLAY from the saved mode. Setup > Keyboard:
Mode (Float over apps = overlay, default / Push apps up = reserve) and Style (Dark / Light).
Look settled on: solid panel, keys unfilled with a thin outline, Enter solid blue (translucent
variants tried first; a fully transparent window background rendered solid dark).

## 33. Touch test of the desktop; fixes (2026-10-09)

Touch-driven walkthrough with a synthetic touchscreen (tools/tablet-test/sunstone-touch.py:
uinput device with the panel's axes, so taps go through libinput and Hyprland's touch transform;
kernel #22 gained CONFIG_INPUT_UINPUT=m as a module only, python-evdev installed). Working:
workspaces, Omarchy menu (Apps list scroll, submenus, Setup > Keyboard checks), Console,
Chromium (page fields + typing, swipe scroll), Disk Usage, Files, bar Full/Close/keyboard,
WiFi/Audio/Battery/Display panels (volume, brightness, power profile change the real values),
notifications (swipe, tap), clock calendar, long-press context menu.
Fixed: keyboard stayed up after closing the focused window (`sunstone-osk watch`, socket2
"activewindow>>,"); Files needed double-tap (Nautilus click-policy single); the floating
keyboard covered terminal prompts (squeekboard-sunstone 1.43.1-6.1, patch 0101: reserve space
for ContentPurpose::Terminal fields, overlay otherwise; re-applied live on layout change).
Open: Chromium's new-tab omnibox is pre-focused, so tapping it shows no keyboard (bar button
works); battery panel has no time estimate (driver reports no current); no audio driver.

## 34. Battery current and temperature from the PMIC (v2-Y staged) (2026-10-11)

Open item from §33: no time estimate, because only the RT9467's charge current was known. Mainline
`mt6359-auxadc` already reads the MT6359P fuel gauge's current through an impedance (IMP)
measurement (`batt_i`, FGADC_R_CON0 0x0d88) and the battery NTC (`batt_temp`). Our DT had the PMIC
`adc` node disabled ("stays with the bootloader"), so the MFD core never created the device.
* Live test without a flash: `linux/sunstone-mods/sunstone_adc_live` (lab only) sets the node okay
  with an OF changeset, creates the device under the PMIC, and wires charger-monitor@5b the way the
  DT now does. `bat_adc` 22545 x 6300/32768 = 4335 mV vs RT9467 4.340 V.
* Gauge current: signed 16-bit, 610.352 uA/LSB (vendor gauge: R_FG_VALUE 5 mOhm, CAR_TUNE_VALUE
  100, so no correction). Checked against the power balance with the input limit lowered: ~+100
  LSB charging, -540..-1310 LSB (about -0.33..-0.8 A) with a 500 mA limit and the screen on.
  Note: mainline returns it unsign-extended (raw 64490 = -1046) and its IIO scales are not
  usable as-is (bat_adc needs /2^15, batt_v has bit 15 set); sunstone_battery does its own math.
* NTC: 47 kOhm, pull-up 61.9 kOhm to 2.8 V (RBAT_PULL_UP_R/VOLT); the vendor table (-40..60 C)
  was extracted from `mt6359p_battery.ko` (.data). 1034 mV -> 30.4 C, plausible on charge.
* Vendor battery profile (DT `mtk_gauge`): two cells, ATL_4V3 and LWN_4V3 (selected by a battery-ID
  ADC we do not read), OCV curves within 2 mV at 25 C; Q_MAX 6500 mAh at 25 C. Its 25 C OCV curve
  replaces the generic table (3.82 V was 50 %, is ~37 %). Cell ~77 mOhm + FG_METER_RESISTANCE
  75 mOhm agrees with the 150 mOhm correction already in the driver.
* `sunstone_battery` (W=1, checkpatch strict 0/0/0): optional IIO channels "ibat"/"temp";
  current_now (4 IMP samples per 10 s poll, + = charging), current_avg (1/4 per poll),
  charge_full(_design) 6.5 Ah, charge_now, temp (TEMP listed only with the NTC channel, so no
  failing thermal zone without it); status Discharging when current_avg < -50 mA even on USB
  (input limit below the load); OCV correction uses the measured current in both directions.
  Without the channels it behaves as before (tested on v2-X's DT).
* Measured live (lab wiring): idle, screen off, 100 mA input limit: -235 mA, 1.05 W; upower
  "discharging, time to empty 25-27 h", temperature 30.4 C; status flips to Discharging ~20 s
  after the limit drops and back to Charging ~30 s after 3 A is restored. A `battery` thermal zone
  appears (29.8 C).
* Installed: `extra/sunstone_battery.ko` `0a5d149c…` (old one in /root/lab/sunstone_battery-v2T.ko).
* **v2-Y** = v2-X with the DT change only (`adc` enabled, label `pmic_adc`; charger-monitor
  io-channels IBAT + BAT_TEMP): `27a233cf…`, LK checker PASS; restaging v2-X from its own kernel and
  ramdisk reproduced `8df2d47b…` byte for byte first. Kernel-view diff = exactly those properties.
  Staged `/root/lab/boot-v2Y.img`. **Not flashed** (p20 = v2-X `8df2d47b…`, fallback
  /root/lab/boot-v2X.img). Expect at boot: mt6359-auxadc autoloads, sunstone_battery may defer
  once, then "PMIC gauge: IBAT … mA, temperature measured".

## 35. RESULT: v2-Y flashed; boot stall removed (2026-10-11)

v2-Y written to p20 (v2-X verified before, readback `27a233cf…`), operator rebooted from the
power menu. Boot: `sunstone-battery 1-005b: PMIC gauge: IBAT -219 mA, temperature measured` at
1.6 s (no defer visible); battery temp 29.5 C; desktop, WiFi, SSH OK. p20 = v2-Y.
* Operator: the boot sits on "A start job is running for /dev/ttyS0" — pre-existing (v2-X's boot
  had it too): three 90 s device waits, `/dev/ttyS0` and `/dev/console` (serial-getty@ttyS0 and
  serial-getty@console from the getty generator; LK appends `console=ttyS0,921600n1`, and the
  placeholder 8250 port never becomes a systemd device) and `/dev/zram0` (Omarchy's
  zram-generator config, but #22 has no zram). Side effect: the 3 A input limit landed only at
  ~93 s. Fixed in the rootfs (masks, `linux/sunstone-rootfs/README.md`), not yet boot-tested.
* zram for #23: `CONFIG_ZRAM=m` (+ ZSMALLOC=m, backends zstd/lzo, default zstd) is NOT
  module-only: with the same pinned build env the System.map symbol set is identical but
  `__free_frozen_pages`, `action_result`, `identify_page_state` change size (page-type code
  under CONFIG_ZSMALLOC). So it needs a kernel #23 + flash. Also: the shipped k22 Image
  (`d13c9131…`) does not reproduce from build22 with KBUILD_BUILD_VERSION=1 and its timestamp
  (`0115f924…`); build22 was restored to k22.config.
* Boot-tested 23:54: no device timeouts; `systemd-analyze` 0.8 s kernel + 8.0 s userspace,
  graphical.target at 8.0 s (was ~90 s+); 3 A input limit at ~7 s (was ~93 s); no failed units;
  upower charging, 30 C.

## 36. Kernel #23 (zram) = v2-Z staged (2026-10-11)

`linux/kernel-23/`: #22 + CONFIG_ZRAM/ZSMALLOC=m (zstd default), release
`7.2.3-sunstone23-dirty`. Reproducible: two clean builds with pinned KBUILD_BUILD_* gave Image
`9deb0efa…` both times (zram.ko, zsmalloc.ko identical). Module tree (54 MB, with panel_sunstone
and sunstone_battery in extra/) installed on the tablet + depmod; #22's tree untouched.
v2-Z = v2-Y with kernel #23: `b9a4da3e…`, DT identical to v2-Y, LK checker PASS, staged
`/root/lab/boot-v2Z.img`. **Not flashed** (p20 = v2-Y `27a233cf…`). Before the reboot into
v2-Z: remove the zram-generator mask (§35). Fallbacks: boot-v2Y.img / boot-v2X.img (#22).
Note: `/lib/modules/7.2.3-dirty` (#19/#21) is gone from the rootfs, so v2-W and older would boot
without modules.

## 37. RESULT: v2-Z (kernel #23) on p20; module trees lost to linux-modules-cleanup; packaged (2026-10-11)

* p20 = v2-Z (`b9a4da3e…`, v2-Y verified before, readback OK). The zram-generator mask (§35) was
  moved to /root/lab/disabled-masks/ before the write. First boot into v2-Z looked hung: kernel
  #23 was up (USB console alive) but **/lib/modules/7.2.3-sunstone23-dirty did not exist**, so no
  WiFi/panel/touch modules, ufw failed, and dev-zram0 waited 90 s.
* Cause: kernel-modules-hook 0.1.7's `linux-modules-cleanup.service` (enabled, runs after each
  boot) deletes every /usr/lib/modules/<kver> that no package owns except the running kernel's.
  The intermediate v2-Y boot (#22) deleted the hand-installed #23 tree; the #23 boot deleted
  #22's; earlier it had taken 7.2.3-dirty (#19/#21), so v2-W and older boot without modules.
* Recovery: cleanup masked over the ACM console; mt7921s chain (6 modules, 108 KB tar.xz) pushed
  with docs/lab/push-fast.sh (sha verified), WiFi up, full #23 tree over SSH; #22 tree rebuilt
  from build22 (original staging lost) and installed. Operator reboot: v2-Z boots to the
  desktop, `running`, 18.2 s (kernel 9.8 s vs 0.8 s on v2-Y: not yet looked at), zram0 3.5 G
  prio 100, ufw active, battery measured, Hyprland.
* Durable fix: `packaging/linux-sunstone-modules` → linux-sunstone23-modules and
  linux-sunstone22-modules 7.2.3-1 built on the tablet and installed (pacman owns both trees,
  60-depmod.hook regenerates indexes). Cleanup service unmasked and run by hand: both trees kept
  ("owned by linux-sunstone2N-modules"). Rule from now on: module trees only via packages.

## 38. Hardware survey; CPU DVFS, volume up, case cover (v2-AA staged) (2026-10-11)

Survey (Fire OS vendor_boot + vendor modules and DT vs. what binds here): the remaining hardware
is listed with chips, mainline status and order in `docs/ROADMAP.md` § Hardware support.
* **CPU DVFS:** `&performance` was disabled in our DT ("stays with the bootloader"); mainline
  mt8188.dtsi already has the cpufreq-hw node and the CPUs' performance-domains, and
  `mediatek-cpufreq-hw` is a module. Live test (`linux/sunstone-mods/sunstone_dt_live`, a lab
  module that sets a node okay with an OF changeset; under /soc the reconfig notifier creates the
  device): MCUPM answers, policy0 cpu0-5 500-2000 MHz and policy6 cpu6-7 650-2200 MHz (16 OPPs
  each), schedutil. Idle 650/650 MHz; big core under load 2.2 GHz; a fixed shell loop: big 1314 →
  1037 ms, little 5086 → 5023 ms (LK had left the little cluster near its top OPP).
* **Volume up / cover:** vendor keypad map entry 0 = KEY_VOLUMEUP on KPCOL0 (GPIO42, single key,
  pull-up); hall sensors "will,hall-wh2509f" screen GPIO1, keyboard GPIO30. Read via the paris
  pinctrl debugfs `pins` (field 6, 4th digit = input level) while the operator pressed keys:
  GPIO42 0 on each of 3 vol-up presses, GPIO1 0 while the cover was closed (8 s), GPIO30
  unchanged (no keyboard), vol-down no effect. → gpio-keys: KEY_VOLUMEUP (GPIO42 as GPIO,
  active low, R1R0_01 pull) and EV_SW SW_LID (GPIO1, active low, wakeup-source).
  `CONFIG_KEYBOARD_MT6779` stays off (not needed).
* Cover behaviour: logind `HandleLidSwitch*=ignore` (no resume path yet) and Hyprland binds
  `switch:on/off:Lid Switch` → `omarchy-brightness-display --no-osd off/on` (installed, reload
  clean, 4 lid binds incl. Omarchy's, whose lock/clamshell need ACPI lid state and do nothing here).
* **v2-AA** = v2-Z (kernel #23, ramdisk, cmdline) + DT: performance-controller enabled,
  gpio-keys + pins. `566990df…`, LK checker PASS, kernel-view diff = exactly those. Staged
  `/root/lab/boot-v2AA.img`, **not flashed** (p20 = v2-Z `b9a4da3e…`).
* Note: the first GPIO log was lost to a parsing bug (awk field 5 instead of 6); re-run.

### 38a. RESULT: v2-AA on p20 (2026-10-11)

v2-AA flashed (v2-Z verified before, readback `566990df…`), reboot to the desktop: `running`,
18.5 s; cpufreq-hw autoloads from the DT (policy0 500-2000, policy6 650-2200 MHz, schedutil);
`input: gpio-keys` at 0.22 s; zram, battery OK.
* Volume up: evdev KEY_VOLUMEUP 1/0 per press; operator: the volume popup appears and the level
  goes up.
* Cover: SW_LID 1/0, logind "Lid closed./Lid opened." and no suspend. First binds on
  `switch:on:Lid Switch` did nothing (operator: screen stayed on): Hyprland matches switch binds
  by device name, ours is "gpio-keys". Rebound as `switch:on/off:gpio-keys` (live reload, no
  flash). Operator: screen off when closed, on when opened; DPMS log matched logind's lid events
  one for one (three 1-3 s close/open cycles in that test, the cover moving near the sensor; the
  first test was one clean 26 s close).

## 39. Accelerometer (MC3416) and auto-rotate (v2-AB staged) (2026-10-11)

* Vendor dtbo fragment@34 (vendor i2c3 = /i2c@11282000 = our i2c-3, the backlight bus) lists
  gsensor@4c "mediatek,mc3416" and gsensor@18 "mediatek,stk8ba58" (two SKUs). Read-only probes:
  0x18 no ACK; 0x4c CHIP_ID (0x18) = 0xa0, reg 0x3b = 0x26 → **MC3416**. Mainline has no driver
  (mc3230.c is the older 8-bit MC3230/MC3510C with another register map).
* Register map from the vendor mc34xx.ko (objdump): MODE 0x07 (0x43 standby / 0x41 wake),
  INTR_CTRL 0x06 = 0, RATE 0x08, X/Y/Z 0x0d-0x12 LE s16, RANGE 0x20. Live (unclaimed chip):
  wake with RATE 0x09 and RANGE 0 → |g| 16068-16203 raw = ±2 g at 16384 LSB/g; back to standby.
* `linux/sunstone-mods/mc3416` (W=1, checkpatch strict 0/0/0): IIO, raw x/y/z + scale
  (0.000598550 m/s²/LSB) + mount matrix (iio_read_mount_matrix), polled, runtime PM (wake on read,
  standby 1 s after). Live via new_device: readings, scale, standby after idle all as expected.
* Orientation: iio-sensor-proxy 3.9 (already installed) picked it up ("left-up" in the usual
  landscape = Hyprland transform 1). With x up in that pose and z out of the glass, the only
  right-handed matrix is the identity. Operator: all four orientations rotate correctly and touch
  matches (USB unplugged for the test).
* `sunstone-autorotate` (rootfs README): monitor-sensor → monitor + touch transform; lock/unlock/
  set; per-orientation bar profiles (portrait bar: the right group ran into the centred clock at
  600 px — clock HH:mm, no weather/agents/monitor; screenshots before/after); closes a
  screensaver when the tablet turns. Screensaver note: the launcher already fits the art to the
  rotated width (9 pt in portrait; my first fractional-size fix was based on a byte-vs-character
  miscount over SSH and was reverted); the cut-off art was a 15 pt screensaver started in
  landscape before the rotation.
* Persistent: DT `accelerometer@4c` "mcube,mc3416" on &i2c3 (identity matrix by default);
  linux-sunstone23-modules 7.2.3-2 with extra/mc3416.ko (installed). **v2-AB** = v2-AA + that node:
  `4b32813c…`, LK checker PASS, diff = the node. Staged `/root/lab/boot-v2AB.img`, **not flashed**
  (p20 = v2-AA `566990df…`).

### 39a. RESULT: v2-AB on p20 (2026-10-11)

v2-AB flashed (v2-AA verified before, readback `4b32813c…`), reboot to the desktop: `running`,
18.2 s; `mc3416 3-004c` bound from the DT at 12.3 s (module autoloaded from the package,
identity matrix), readings OK; sunstone-autorotate + monitor-sensor running from the session,
landscape (transform 1), bar profile landscape. The sensor stays runtime-active while
iio-sensor-proxy holds a claim (it polls); it drops to standby only without a client.
* Follow-up (operator): weather was missing in portrait (by design of the first profile) and
  apps did not adjust. Weather restored to the portrait profile (fits after the HH:mm clock:
  screenshot clock | weather | full close osk wifi audio battery, no overlap). "Apps" = floating
  windows: the only open window, TUI.float (Disk Usage), sat at x = -138, 876x600 after the
  rotations. sunstone-autorotate now refits floating windows on the panel after each rotation
  (shrink to the usable area from `reserved`, then hl.dsp.window.center): portrait 580x600 at
  (10,118); landscape back at (210,45), 580x345 above the on-screen keyboard. Shrink only.

## 40. On-screen keyboard: auto-show only where typing is needed; overlay over terminals (2026-10-11)

Operator: don't open the keyboard unless the app needs it; let the app keep its space with the
keyboard as an overlay at the bottom.
* `sunstone-osk watch` now also follows `activewindow>>class,…`: classes in
  `~/.config/sunstone/osk-noautoshow` (default TUI.float, org.omarchy.screensaver) turn
  squeekboard's auto-show off (gsettings screen-keyboard-enabled), others on. Checked: Disk Usage
  (TUI.float) focused → autoshow false, hidden, reserved bottom 0.
* squeekboard-sunstone 1.43.1-6.2: patch 0102, `SQUEEKBOARD_TERMINAL_RESERVE=0` drops 0101's
  terminal exception. Built natively on the tablet (makepkg -C, ~25 min) and installed.
  `sunstone-osk mode overlay|terminal|reserve`: overlay (default) = float over everything,
  terminal = 0101's behaviour, reserve = stock; Setup > Keyboard > Mode gains "Float, push up for
  terminals" (omarchy-arm menu). Checked: a new terminal keeps 1000x600, keyboard visible over
  its bottom, reserved bottom 0.
* Note: the OSK watcher and the autorotate daemon must be (re)started inside the session; from
  SSH, a pkill pattern that also appears in the SSH command line kills the SSH shell itself.

## 41. Audio stage 1: speakers (kernel #24, v2-AC staged) (2026-10-12)

Vendor audio (vendor DT + dtbo fragments @7 afe, @8 accdet, @71 sound, @2/@3 dbmdx):
* Speakers: MT6359 "Headphone L/R Ext Spk Amp" → external amplifier; pin states extamp_on/off
  drive GPIO138+139 together; spk-pa-5v-en GPIO137 with ext-spk-amp-vdd-on-time-us 5000.
  `mediatek,tfa_debug` (on the roadmap as an amp hint) is the ATF logger, not an amplifier.
* Headset: no 3.5 mm jack; USB-C analog via a was4780 switch (i2c3 0x42) + MT6359 accdet,
  hp_extamp GPIO134. Microphones: "amic-codec", 2 channels. dbmd4 (SPI2) = Alexa wake-word DSP
  with its own firmware (dsp_sunstone.bin), not needed for audio. PCM pins 121-124 (DSP/BT) left.
* Mainline: mt6359.c has the "Headphone L/R Ext Spk Amp" outputs; mt8188-mt6359 machine driver
  (Genio-style card: DL_SRC_BE → &pmic 0, audio-routing). It has no GPIO amplifier hook, so
  kernel #24 adds `aux-devs` parsing to the MediaTek card (linux/kernel-24) and the DT uses two
  simple-audio-amplifier nodes (enable GPIO138 / GPIO139, VCC = regulator-fixed on GPIO137,
  5 ms startup), routed from Headphone L/R Ext Spk Amp. AFE prerequisites were already there
  (adsp_audio26m enabled, AUDIO power domain, watchdog resets); codec child `audio-codec` with
  the vendor's mt6359codec values; #sound-dai-cells on the PMIC; audio pins 101-106.
* Kernel #24: reproducible (Image `3ec52c29…` twice), linux-sunstone24-modules 7.2.3-1
  installed next to 22/23. Tablet has pipewire 1.6.9, wireplumber 0.5.18, alsa-utils,
  alsa-ucm-conf (no pipewire-alsa).
* **v2-AC** = v2-AB DT + audio, kernel #24: `e383bd00…`, LK checker PASS, kernel-view diff =
  the audio nodes only. Staged `/root/lab/boot-v2AC.img`, **not flashed** (p20 = v2-AB).

### 41a. v2-AC on p20: card blocked by the SOF links; p26 needs repair (2026-10-12)

v2-AC flashed (v2-AB verified before, readback `e383bd00…`); boots to the desktop on #24.
`mt8188-audio 10b10000.audio-controller: mtk_afe_combine_sub_dai(), num of dai 26`, then
`mt8188_mt6359 sound: ASoC: CPU DAI SOF_DL2 not registered`, no card. The MT8188 card always
carries the four AFE_SOF_* links, whose CPU DAIs exist only with an ADSP running SOF (every
upstream MT8188 board has `mediatek,adsp`). Patch 0002 (linux/kernel-24): without an ADSP the
common card probe drops the AFE_SOF links (devm copy of the link table, original restored on
unbind; nothing else indexes the table). Sound is all modules, so only snd-soc-mtk-common.ko
changes (Image unchanged): linux-sunstone24-modules 7.2.3-2 installed (pacman -Qkk clean). The
AFE could not be unloaded (in use), so the fix takes effect at the next boot.
Also: `EXT4-fs error … group 46, block bitmap and bg descriptor inconsistent`; the initramfs
preen logged exit 4 ("RUN fsck MANUALLY"). `/etc/sunstone-fsck-repair` set for an `e2fsck -fy`
on the next boot (§30 mechanism).

## 42. Root filesystem damage; backup over WiFi; WiFi stall under load (2026-10-12)

* p26 is effectively ext2: features `ext_attr dir_index filetype sparse_super large_file` (no
  has_journal, extents, flex_bg, metadata_csum), mounted by the ext4 driver "without journal".
  Every unclean stop leaves metadata damage.
* Damage this time: the makepkg directory `~/pkg/linux-sunstone-modules` (inode 1182342) became a
  corrupt directory block ("bad entry in directory … comm sftp-server"); its contents (module
  tars, built packages, makepkg src/pkg dirs) went to /lost+found as #1182343-#1182393 and
  #1220615. Also six orphaned SQLite rollback journals (12824 B, #3063814-#3063938) and the old
  #2893249 (13.9 MB data, Sep 28). Two `e2fsck -fy` passes (marker): still "Filesystem still has
  errors" — "Couldn't fix parent of inode 1182343/1182342: Couldn't find parent directory entry"
  (the corrupt directory and its first child). Marker kept set.
* Clean shutdown not proven: the journal ends at systemd-shutdown's SIGTERM, ramoops kept no
  console record. Test planned after the repair: one ordinary menu reboot, then read the preen
  result ("clean" → shutdown is fine).
* Backup (operator: yes): a single `tar | zstd` stream over SSH died at 7.06 GB: the WiFi firmware
  stalled under sustained load — `mt7921s … Message 000500c0 (seq N) timeout` every 3 s for
  ~30 s, then `driver own failed`, then recovered by itself. Switched to a resumable rsync pull
  (`-aHAX --numeric-ids --one-file-system --fake-super --partial --zc=zstd --bwlimit=6000
  --timeout=120`, up to 8 attempts) into backup/sunstone-20261012/rootfs/ (btrfs, ownership in
  user.rsync.%stat xattrs; restore with rsync back as root). Package list:
  backup/sunstone-20261012/pkglist-20261012.txt.
* Next (operator approved): delete the build artifacts and SQLite journals from /lost+found after
  the backup, repair once more, then `tune2fs -j` (journal), then the clean-reboot test.
* Backup done: rsync attempt 1, rc 0, 286,908 files, 16.6 GB, ~5.8 MB/s, no stall
  (backup/sunstone-20261012/rootfs, 975-package list). Note: with --fake-super, symlinks are
  stored as small files holding the target (+ xattr); a restore with rsync --fake-super recreates
  them; do not read libraries out of the mirror by name without resolving those.
* /lost+found cleaned (build artifacts, SQLite journals) except #1182343, whose block the kernel
  rejects ('.' rec_len 4096, no '..'; rm: "Directory not empty"), and #2893249 (kept). mkdir in
  ~/pkg also fails "Structure needs cleaning" (dangling entry to 1182342).
* Initramfs (linux/initramfs, built as linux/initramfs-24.cpio.gz `f3f68f3b…`): + debugfs, tune2fs
  (e2fsprogs 1.47.4 from the rootfs; libs identical, + libss.so.2), and two markers: 
  etc/sunstone-fsck-debugfs (debugfs -w -f before the repair, with the repair marker only) and
  etc/sunstone-fsck-journal (tune2fs -j after a check with exit < 4, if no journal). Tested under
  qemu-aarch64-static with the initramfs libs on a scratch ext2 image (journal added, clri ran).
* Sound fix: the pkgrel 2 module was not relinked (single .ko target); full incremental
  `make modules` relinked it (Image unchanged `3ec52c29…`; fresh modules_install: only
  snd-soc-mtk-common.ko differs) → linux-sunstone24-modules 7.2.3-3, installed (`b5ad743f…`).
* **v2-AD** = v2-AC (kernel #24, same DT) + the new initramfs: `14daae0c…`, LK checker PASS.
  Staged /root/lab/boot-v2AD.img, not flashed. Markers set on the tablet: repair, journal, and
  debugfs = `clri <1182343>`, `clri <1182342>`.

## 43. v2-AD flashed: p26 repaired and journaled; sound card -EBUSY = static ALSA minors

* v2-AD flashed to p20 (operator: "go ahead and run the flash"): p20 before `e383bd00…` (v2-AC),
  readback `14daae0c…`. Menu reboot.
* /var/log/sunstone-fsck.log: debugfs `clri <1182343>`, `clri <1182342>` exit 0; e2fsck cleared
  the two dangling entries (/lost+found/#1182343 and **/home/alarm/pkg** — inode 1182342 was ~/pkg
  itself, not its subdirectory), fixed bitmaps/counts, exit 1; `tune2fs -j` exit 0 (256 MB
  journal). Markers removed. p26 now `has_journal`, state clean, mounted ext4. ~/pkg held nothing
  else (empty in the backup; the corrupt child was unreadable): recreated empty, alarm:alarm.
  /lost+found keeps #2893249.
* Sound: patch 0002 works (no SOF_DL2 error); the card now fails at snd_card_register with
  -EBUSY, no other message. Cause: CONFIG_SND_DYNAMIC_MINORS was off; static minors give each
  card 8 PCM devices (playback minors 16–23, capture 24–31), the MT8188 card has 16 FE PCMs, so
  PCM 8's playback minor = PCM 0's capture minor → snd_register_device -EBUSY.
* Fix: sound.fragment + `CONFIG_SND_DYNAMIC_MINORS=y`, `CONFIG_SND_MAX_CARDS=32` (config diff:
  only those two). Reproducible rebuild: Image unchanged `3ec52c29…` (no reflash); changed
  modules: ALSA core only (snd, snd-pcm, snd-timer, snd-hwdep, snd-rawmidi, snd-ctl-led,
  snd-seq-midi, snd-usb-audio). linux-sunstone24-modules 7.2.3-4 (tar `87647f1a…`), installed;
  snd.ko on disk = build (`16748bef…`). Live reload impossible (snd_soc_mt8188_afe in use) → takes
  effect next boot; that reboot is also the clean-shutdown test.
* Reboot with pkgrel 4: card 0 "sunstone" registered, 16 PCMs (pcmC0D0p..D15c). Clean-shutdown
  test passed: initramfs preen "clean", e2fsck exit 0 (mount count 3).
* **Speakers work.** Path (from the mt8390-evk UCM, same machine driver): O176 I070 + O177 I071
  on, `HP Mux` = Audio Playback, Headset Volume 0 (-10 dB); quiet 440 Hz tone (-20 dBFS) on
  plughw:0,0: no errors, GPIO137/138/139 high during playback; operator heard left and right.
* UCM profile (linux/sunstone-rootfs/usr/share/alsa/ucm2) → WirePlumber HiFi, default sink
  "Built-in Audio Speakers"; pw-play of both tones at volume 0.25: rc 0.
* Channel map confirmed by the operator: left channel (tone-left) → left speaker, right channel
  → right speaker. Speaker L = GPIO138 amp, R = GPIO139 (DT routing correct, no swap needed).

## 44. Microphones: wiring identified, AFE uplink outputs zeros (open)

* Wiring (from the vendor machine driver `mt8188-sunstone.ko`, link table decoded from its ELF
  relocations): `UL_SRC1_BE` codecs = **mt6359-sound/mt6359-snd-codec-aif1 + amic-codec/amic-aif**;
  DMIC_BE, PCM1_BE, ETDM*_IN_BE = snd-soc-dummy. So the built-in mics are **analog mics on the
  MT6359** (MTKAIF uplink), not SoC DMICs (GPIO125 is a plain GPIO "mosctrl1" on stock) and not
  the DBMD4 (PCM1 = dummy). Vendor `/vendor/etc/audio_device.xml` (debugfs dump from
  super-info/vendor.img): DualMic = PGA_L AIN0 + PGA_R AIN2, ADC_L/R Preamplifier, MISO0 UL1_CH1,
  MISO1 UL1_CH2; CAPTURE_UL4_FROM_ADDA = O034 I168 + O035 I169 — identical to our settings.
* Our capture (hw:0,10 = UL4) returns exact digital zeros (also S32 raw, 96 kHz, both channels).
  DAPM: whole path powered (AIN0/2, MIC_BIAS_0/2, PGA/ADC L/R, MISO0/1, UL_SRC, AIF1TX, MTKAIF_TX;
  AFE ADDA Enable/Capture Enable/MTKAIF_CFG, aud_adc on). MTKAIF calibration did not log a failure.
* Isolation with docs/lab/afe-poke.py (/dev/mem, only while the AFE is active):
  - DL2 → O034/O035 (I070/I071) → UL4: **works** (tone on L only) → memif/DMA/interconnect fine.
  - CONN34_5/35_5 = 0x100/0x200 (I168/I169 set). UL_SRC_CON0 0x00060001, UL_DL_CON0 0x60006001,
    MTKAIF_CFG0 0x80010000, AUD_PAD_TOP 0x38, ADDA_TOP_CON0 0x100, ULCF coeffs non-zero.
  - Still zero after: RX_FIFO_ON (PAD_TOP 0x39) + UL_SRC restart; MTKAIF IF loopback (CFG0 bit0)
    during playback; ungating UL_TML/TML (TOP_CON0 bits 18/27); ADDA_TOP_CON0 bit 8 clear / bit 0
    set; UL_SRC_CON1 sine generator (MT8192 layout, 0x08c18c18); codec AIF Out Mux = Sgen.
  - Vendor snd-soc-mt8188-afe.ko writes the same UL/MTKAIF values (UL event: UL_SRC_CON0 mask 0x2;
    mtkaif cfg: CFG0 0x80010000, PAD_TOP |0x8, RX_CFG2 mask 0xf100).
  → The AFE ADDA uplink (UL_SRC → I168/I169) produces nothing even from internal sources; the
    cause is upstream of the interconnect inside the AFE (clock/power/enable not yet found).
* Next ideas: dump the full AFE register space (0x0000–0x3fff) during capture on our kernel and
  diff it with the stock Android kernel during a recording (needs Fire OS boot, or the vendor
  module's init tables); check the 'ADDA_HOSTLESS_LPBK' vendor path; audsys clock parents
  (top_a1sys_hp / audio_h) and the infra/peri audio bus clocks.

## 45. Ambient light sensor and auto-brightness (v2-AE staged)

* Chip: LTR-578ALS at i2c3 0x53 (vendor `mediatek,alsps` + ltr578.ko, INT GPIO11 unused). PART_ID
  0xb1; registers MAIN_CTRL 0x00 / ALS_MEAS_RATE 0x04 / ALS_GAIN 0x05 / ALS_DATA 0x0d-0x0f are
  the LTR-308's, so mainline `ltrf216a` (no part-ID check) drives it as `ltr308`.
  CONFIG_LTRF216A=m (linux/kernel-24/light.fragment; Image unchanged `3ec52c29…`) →
  linux-sunstone24-modules 7.2.3-5 (tar `cf210cdc…`), installed.
* Live test (`echo ltr308 0x53 > i2c-3/new_device`): iio:device2, 0 counts at gain 3/100 ms, 9
  counts (0.45 lux) at gain 18/400 ms — dark room at 05:00, sensor alive. iio-sensor-proxy shows
  "Has ambient light sensor" from inside the session (SSH is polkit-denied, as with the
  accelerometer).
* Lux factor: the vendor ltr578_als_read reads ALS (0x0d, 3 bytes) and 0x0a (3 bytes), scales by
  100 and divides by 1800 with cal_factoy from the DT (0x1b5 0x1db 0x1db 0x248); the LTR-578
  datasheet could not be fetched (Mouser/Farnell hang up, alldatasheet 403). ltr308's 0.6 is used;
  auto-brightness only needs a monotonic value.
* `sunstone-autobrightness` (rootfs, launched from sunstone-tablet.lua after autorotate): log
  curve 0→8 %, 5→14, 20→25, 80→40, 250→60, 600→80, 1500→100; STEP 4, HOLD 600 s after a manual
  change, lock file. Started in the session: backlight 128 → 20 of 255 within 5 s.
* DT: `light-sensor@53 { compatible = "liteon,ltr308"; }` under &i2c3. **v2-AE** = kernel #24 +
  initramfs-24 + this DT: `162cddbd…`, LK check PASS, staged /root/lab/boot-v2AE.img (p20 = v2-AD
  `14daae0c…`). Not flashed. Until flashed the sensor exists only via the manual new_device.
* Datasheet (references/LTR_578ALS_01_FINAL_DS_V1_4-1903823.pdf, §10.1, p.26 of 41): Lux =
  0.8 × ALS_DATA / (GAIN × INT), GAIN 1/3/6/9/18, INT 0.25/0.5/1/2/4 for 25…400 ms; 0x0a-0x0c =
  CLEAR_DATA. → kernel-24 patch 0003: `ltr578` chip_info (clear data, multiplier 80) + binding;
  modules pkgrel 6 (tar `02aa0cfb…`; a first pkgrel-6 build had shipped unchanged because the
  source edit's assertion failed — rebuilt). Live: name ltrf216a, 1 count at gain 3/400 ms =
  0.0667 lux (formula applied). DT compatible → liteon,ltr578; **v2-AF** `4793a1ec…` (kernel #24
  + initramfs-24 + DT), LK PASS, staged /root/lab/boot-v2AF.img; v2-AE discarded. Not flashed.
* v2-AF flashed (operator: "go ahead and flash v2-AF"; p20 before `14daae0c…`, readback
  `4793a1ec…`) and rebooted: preen clean (exit 0), light-sensor@53 probed from the DT
  (iio:device0), autobrightness up with the session. Operator: a torch raised the brightness
  only a little and the dark-room level was too dark → curve 0:20 2:28 8:38 25:50 80:65 250:82
  700:100 (was 0:8 … 1500:100; the tinted glass keeps readings low). Added `set N` / `auto`, a
  10 s tick (re-evaluate without a sensor event, resume file cancels the hold) and the menu page
  Setup > Brightness (Auto, 25/50/75/100 %). Tested in-session: set 75 → 191/255 locked, auto →
  51/255 (20 %) within a tick. brightnessctl set is session-only (SSH: Operation not permitted).
* Operator: the Brightness page closed too fast after a pick. Each action now ends with
  `omarchy menu summon setup.brightness` (omarchy-arm commit after 75069e5), so the page comes
  back with the new ✓ and stays until dismissed by a tap outside.
* Operator: Auto should close the menu and show the brightness bar. `auto` now unlocks,
  writes "resume" into the follower's FIFO (monitor-sensor → FIFO held open on fd 3; a
  SIGUSR1 did not work: bash 5.3 resumes the timed read after a trapped signal, the host's bash
  returns 142) and shows `omarchy-osd -i brightness -p N -d 3000`. In-session: set 50 → 128/255
  locked, auto → 51/255 unlocked at once. Level picks still reopen the page.
* Operator: the OSD bar cannot be dragged. New shell panel plugin `omarchy.brightness`
  (omarchy-arm, kind panel; PanelWindow on a light scrim, PanelSlider 1-100 % with a tall touch
  area, ToggleSwitch Auto; reads `brightnessctl get/max` + `sunstone-autobrightness status` every
  second, slider → `lock` + brightnessctl, Auto → `resume` (new subcommand, auto without the OSD).
  Setup > Brightness now summons it (the submenu is gone). Screenshot (grim in-session) shows the
  card; the operator dragged it to 47 % during the test (log "120 255 locked").

## 46. Bluetooth (modules pkgrel 7, no flash) (2026-10-12)

* Chip: the MT7902's second SDIO function, `mmc2:0001:2` = 037a:790a, was present and unbound
  (WiFi is function 1, 037a:7902, `mt7921s`). The vendor driver is `btmtk_sdio_unify.ko`
  (alias v037Ad7961). Mainline `btmtksdio` already lists MT7902 (0x790a) and its firmware
  `mediatek/BT_RAM_CODE_MT7902_1_1_hdr.bin`, which linux-firmware had installed; bluez 5.87 was
  installed. Only `CONFIG_BT_MTKSDIO` was unset in kernel #24 (CONFIG_BT/BT_MTK already =m).
* `linux/kernel-24/bluetooth.fragment` (CONFIG_BT_MTKSDIO=m) merged into k24.config: diff is the
  one line; reproducible build, Image unchanged `3ec52c29…`; the only new module is
  kernel/drivers/bluetooth/btmtksdio.ko (every other .ko byte-identical to pkgrel 6). Staged
  with extra/ from the pkgrel-6 tar → modules-7.2.3-sunstone24-dirty.tar `6a11aad7…`
  (host copy `_k20/`, old tar kept as `-r6.tar`), linux-sunstone24-modules 7.2.3-7 built on the
  tablet and installed.
* `modprobe btmtksdio`: `Bluetooth: hci0: HW/SW Version: 0x008a008a, Build Time: 20250826211444`,
  `Device setup in 3102111 usecs`; hci0 bound to function 2. udev autoloads it from now on
  (modules.alias `sdio:c*v037Ad790A*`). `systemctl enable --now bluetooth`: controller
  <mac> "sunstone", Powered yes; a 12 s `scan on` found three devices; WiFi stayed
  associated (5.2 GHz, ping 6 ms) with both SDIO functions active. rfkill: no blocks. The bar
  already lists `omarchy.bluetooth` (shell.json), not screenshotted (display was DPMS-off).
* Open: pair a real device (audio sink → PipeWire a2dp, keyboard); watch the WiFi stall under
  load (§42) with BT active; Omarchy's bluetooth.sh leaves AutoEnable stock, power state via
  rfkill (omarchy-bluetooth-power).

## 47. RTC (v2-AG staged) (2026-10-12)

* The MT6359 RTC node was in our DT but `status = "disabled"` (the MFD core then never creates
  the cell); rtc-mt6397 is built =m. No /dev/rtc, so every boot starts in 1970 until NTP.
* Live test: `sunstone_dt_live` cannot do it (a bare platform device has no MEM/IRQ resources,
  probe -22). New lab module `linux/sunstone-mods/sunstone_rtc_live` flips the node to okay and
  calls mfd_add_devices with the mt6359-rtc cell (MEM 0x588/0x3c, IRQ MT6358_IRQ_RTC 64 in the
  PMIC's domain). Result: `mt6397-rtc mt6359-rtc: registered as rtc0`, IRQ 266 (hwirq 64), the
  clock ticks (since_epoch +3 in 3 s). The uninitialised RTC read 2070-01-03, hctosys jumped the
  system clock there for ~0.4 s (resolved flushed caches, journald rotated), then
  systemd-timesyncd re-synced and wrote the NTP time back: `hwclock -r` = `date -u`.
  One-time: the RTC now holds the right time.
* Preloader concern (DT comment): the mainline driver only writes TC/AL/IRQ_EN + WRTGR and reads
  BBPU for CBUSY; it never touches OSC32CON/BBPU/spare (the vendor's fg_init state lives in the
  spare registers). So the "RTC 32K mode setting wrong" check should not be affected; verify on
  the first reboot (preloader log via sunstone_logdump if it goes to recovery).
* DT: rtc node enabled (comment rewritten). **v2-AG** = kernel #24 + initramfs-24 + this DT:
  `d2052a3d…`, LK check PASS, kernel-view diff vs AF = the removed status line only,
  kernel+ramdisk pages identical to v2-AF. Staged `/root/lab/boot-v2AG.img` (sha verified on the
  device); p20 = v2-AF `4793a1ec…` (readback checked). **Not flashed.**
* After the flash: rtc0 at boot, `timedatectl` RTC time, system clock right before WiFi; the
  initramfs fsck still runs with date 1970 (module loads later; broken_system_clock stays).
* **v2-AG flashed** (operator: "flash v2-AG"; p20 before `4793a1ec…`, readback `d2052a3d…`),
  `systemctl reboot`, SSH back in 24 s, `running`, desktop up (tty1 autologin → Hyprland),
  Bluetooth and btmtksdio up by themselves, preen clean. `rtc0` registered at 3.66 s and
  hctosys set the system clock to the right time (`08:45:26`) before WiFi; `timedatectl`
  shows the RTC time. LK log (sunstone_logdump rebuilt for #24, `/root/lab/sunstone_logdump-k24.ko`):
  no "32K mode setting wrong", no recovery; `rtc_init powerkey1 = 0xA357, powerkey2 = 0x67D2`
  (spare-register magic intact), `bbpu = 0x81`, `osc32con = 0xDE71`.
* Year quirk: the preloader prints `Current RTC time:[2094/10/12 8:45:14]`, register
  `yea = 0xC77E` → year field 0x7E = 126. Mainline rtc-mt6397 stores tm_year (years since 1900)
  raw and maps the hardware range with start_secs 1968 in the RTC core, while the preloader and
  the vendor kernel read the field as years since 1968. Linux reads it back correctly; only
  Fire OS would see 2094 if it were ever booted on this RTC. Harmless for the boot checks.

## 48. GPU DVFS (v2-AH staged) (2026-10-12)

* State before: one-OPP table, 390 MHz at the 750 mV LK left on vproc2; vproc2 and
  vsram_others named only (no ranges), so no voltage could ever be written. Speed bin from the
  efuse (nvmem0 = mt8188-efuse, byte 0x581 = 0x06, bits 0-2) = **6**. Clock tree live:
  mfgpll → mfg_ck_fast_ref → mfgcfg_bg3d, all 390 MHz; top_mfg_core_tmp off.
* Live clock test, no flash: `linux/sunstone-mods/sunstone_gpu_clk` (clk_set_rate on the gpu
  node's clock; the mtk gate carries CLK_SET_RATE_PARENT, the fast_ref mux too, so the PLL
  moves with the mux notifier parking on core_tmp). `rate=950000000` → mfgpll/fast_ref/bg3d
  949999756 Hz, vproc2 untouched at 750 mV (the 0x70 entries run 915/950 MHz at 750 mV).
  glmark2-es2-wayland --off-screen, 7 scenes x 5 s, in-session: **311 → 518** (build 348→530,
  bump 551→874, effect2d 386→1149, refract 32→118 fps); GPU zone 40.4 → 41.4 °C; no panfrost
  faults; Hyprland unaffected. rmmod restored 390 MHz. glmark2 2023.01 installed on the tablet.
* DT (v2-AH): `&gpu` uses the stock `gpu_opp_table` (390 @ 575 mV … 950 MHz) and keeps the
  inherited speed-bin nvmem cell (the /delete-property/ lines are gone); the one-OPP table is
  removed. Rails as mt8188-geralt: vproc2 → name "vgpu", 550-800 mV, coupled with
  vsram_others → name "vsram_gpu", 750-800 mV, coupled-max-spread 6250 (the built-in
  mtk-regulator-coupler matches "vgpu"/"sram" by name and keeps SRAM ≥ core). Labels unchanged,
  so the MFG0/MFG1 domain-supplies still resolve. Nothing on the rootfs or in the lab modules
  uses the old names (grepped /etc, /usr/local, systemd, ~/.config).
* Mask note (corrected after the flash): the 950 MHz OPP runs at **750 mV** on this unit, i.e.
  the 0x70 entry for bin 6 is the one selected, so the speed bin does select the vendor's own
  voltage for this segment. (My pre-flash reading of a raw AND against the mask was wrong.)
* Expected at boot: the regulator core clamps vsram_others 850 → 800 mV (max) at registration;
  panfrost_devfreq_init sets the 390 MHz OPP → vgpu 575 mV, SRAM 750 mV (coupler): the first
  voltage writes on this hardware. simple_ondemand then scales 390-950. gpu-thermal /
  gpu1-thermal cooling maps (mt8188.dtsi) get real states.
* **v2-AH** = kernel #24 + initramfs-24 + this DT: `2f795b33…`, LK check PASS, kernel+ramdisk
  pages identical to v2-AG, staged `/root/lab/boot-v2AH.img` (sha verified). p20 = v2-AG
  `d2052a3d…`. **Not flashed.** Fallback: /root/lab/boot-v2AG.img.
* Verify after the flash: `cat /sys/class/devfreq/13000000.gpu/available_frequencies` (13
  entries), vgpu/vsram_gpu microvolts at idle (575/750) and under glmark2 (800/800 at 950 MHz),
  score ≥ 518, `dmesg | grep -iE "panfrost|coupl|regulator"` clean, GPU zones under load.
* **v2-AH flashed: no desktop.** `regulator regulator.14: max_spread value invalid` →
  `failed to register VPROC2` → the whole mt6359-regulator probe failed (-EPERM), no GPU.
  Cause: `regulator-coupled-max-spread` must be on BOTH coupled nodes (geralt has it on both;
  my grep had cut the vgpu node short). v2-AI = AH + max-spread on vgpu (`a757b69f…`), flashed.
* **v2-AI: regulators OK, GPU not.** vgpu 550 mV / vsram_gpu 750 mV after registration (the
  coupling balance parks a rail with no consumer at its constraint minimum);
  `genpd genpd:0:13000000.gpu: adding device link failed!` → `Fatal error during GPU init`,
  all mfg domains off-0, rebind fails even with vgpu held at 750 mV (`sunstone_vgpu_live`,
  new lab module). Root cause from the code: `_regulator_enable()` runs
  `regulator_balance_voltage()` for a coupled rail, and the MediaTek coupler returns **-EPERM
  for the SRAM rail unless its use_count is 0**; with `regulator-always-on` the use count is
  already 1, so MFG1's `scpsys_power_on` → `regulator_enable(vsram_gpu)` failed silently and
  MFG2 (core0) could not come up. geralt has no always-on on either rail.
* **v2-AJ** = AI minus always-on on vsram_gpu, vgpu min 575 mV (table minimum, so the
  registration balance parks it at a table voltage): `7670212f…`, LK PASS, flashed (readback
  OK), reboot 36 s to SSH, desktop up. panfrost: `clock rate = 390000000`, mali-g57 0x9093,
  renderD128; 16 OPPs 390…950 MHz, simple_ondemand; idle vgpu **575 mV**, vsram_gpu 750 mV,
  mfg0-3 off when idle (runtime PM). Under glmark2 (1 s trace): 670 MHz @ 662 mV, then
  **950 MHz @ 750 mV, vsram 756 mV** (coupler spread), mfg2 on, GPU zone 41.7 °C max.
  Scores: 7-scene set **521** (fixed 950 MHz: 518; fixed 390 MHz: 311). No panfrost faults.
  p20 = v2-AJ. Fallbacks on the tablet: boot-v2AG.img (no DVFS).
* Follow-ups: vsram_gpu now switches off with MFG1 (as on geralt); watch for anything else
  that silently needed vsram_others. Thermal throttling of the GPU is now possible (cooling
  states) but untested. `sunstone_gpu_clk` / `sunstone_vgpu_live` stay as lab tools.

## 49. Hardware video decode: IOMMU SMC solved, decoder probes, LAT faults (2026-10-12, open)

* Why the IOMMUs were off: MTK_SIP_KERNEL_IOMMU_CONTROL (0xC2000514). Vendor mtk-smi.ko
  (`mtk_smi_larb_config_port_mt8188`, objdump) calls it with a1 = (3 << 8) | larb, a2 = mmu
  mask; mainline passes (cmd 0, larb, mask). Live probe (`sunstone_smc_probe`): mainline layout
  → -1 (not supported); vendor layout → 0 for larbs 0-4, 19, 23, 25; larb 21 → -2 (VDEC1 off
  at the time). Vendor mtk_iommu_mt8xxx.ko also uses cmds 1/2 (secure bank backup/restore) and 4.
* Kernel #25 = #24 + `linux/kernel-25/0001` (mtk-smi: retry with the legacy layout on -1, warn
  and fall through on failure). Modules packaged (linux-sunstone25-modules 7.2.3-1).
* v2-AK (`e2308c92…`, flashed): VDO + VPP IOMMUs on, larb21/23, video_decoder, SCP cluster +
  core 0 (reserved DRAM 0x50000000/8 MB, GPIO98 VREQ pin as the vendor's scp_default). Display
  engines still without iommus. Boot: both IOMMUs bind their larbs (no "Enable iommu fail"),
  SCP boots `mediatek/mt8188/scp_c0.img` ("geralt_scp_v2.0.27748"), `/dev/video0` =
  mtk-vcodec-dec "MT8188 video decoder": S264/S265/VP8F/VP9F/AV1F → MM21; /dev/media0; desktop
  and everything else unchanged. GStreamer upgraded as a matched set to 1.28.8 (gst-plugins-bad
  for v4l2codecs: v4l2slh264dec etc.). Test clips in /tmp on the tablet (test1080.mp4 H.264,
  test720_hevc.mp4), references on the PC scratchpad.
* **Decode fails**: `v4l2slh264dec`: "Not enough memory to decode H264 stream"; kernel:
  `core decode timeout: pic_0/1` (cmd=1 type=0, 1000 ms) and a burst of
  `mtk-iommu 14018000.iommu: fault type=0x280 iova=0x1fb7xxxxx pa=0x0 master=…(larb=23 …)
  layer=1/0 read` — the LAT stage (larb 23, VPP IOMMU, region 1 = 4-8 GB IOVA) reads pages that
  are not mapped. `sunstone_ptwalk` (CPU-side walk of the page table at PT_BASE 0x34b0001 =
  PA 0x1_034b_0000, read back with `sunstone_iommu_peek`: PT_BASE/CTRL/INT regs as written) shows
  for the faulting IOVAs an L1 descriptor present (L2 table at 0x1_029b_a800) and the L2 PTE = 0:
  the kernel mapped the neighbouring pages but not these, i.e. the LAT reads just past (or
  beside) a mapped buffer, then the core stage waits forever. The hardware walk itself is
  faithful (layer=1 faults prove the L1 read above 4 GB worked), so the "page tables above
  4 GB" theory is dead; the kernel #26 experiment (mtk_iommu without PGTABLE_PA_35_EN,
  `_k20/build26`, v2-AL `c4e94cea…` staged on the tablet, modules package installed) was
  **not flashed** and the source change is reverted.
* Open leads, in order: (1) which buffer ends at the fault IOVA (bitstream vb2 buffer vs the
  LAT working buffers: wdma/ube, err_map, slice_bc, mv) — the vcodec debug knobs are not in
  this build (no /sys/kernel/debug/vcodec, no module params), so add a dev_info in
  mtk_vcodec_mem_alloc or build with the debug option; (2) the fault master ids
  (0x21000800, 0x02000800, 0x05000800, 0x11000800, 0x55000800) all decode to larb 23 port 0,
  which looks wrong for mt8188's 3-bit sub-common ids — check the decode against the vendor
  fault format; (3) larb 21 (core) with VDEC1 on: does the legacy SMC still return -2, and is
  the core stage even starting (a core-side fault would show on 1c028000.iommu — none seen);
  (4) compare with the vendor DT: the decoder there has `dma-ranges = <1 0 0 0x40000000 1 0>`
  and iommus port 0x102E6 (region bit), and the vendor DT runs the LAT's larb 23 on the
  VPP IOMMU as well; (5) SCP firmware ↔ driver ABI (VSI struct layout) if the addresses the
  firmware programs are off by a constant.
* Lab modules added: sunstone_smc_probe, sunstone_iommu_peek (bank 1-4 reads overflow the
  0x1000 map: fix before reuse), sunstone_ptwalk.
* **Solved (2026-10-12 afternoon).** The LAT overran the *error-map* buffer whatever its
  size (17 KB → 20 KB run, 64 KB, 2 MB: faults always started exactly at its end), and the
  bitstream itself sat elsewhere: the firmware was reading the bitstream address from the
  slot where the kernel wrote err_map. Root cause: the geralt SCP firmware
  (`geralt_scp_v2.0.27748`, linux-firmware's only MT8188 image) speaks the **extended VSI**
  but reports `dec_capability 0x41f20` without MTK_VDEC_IS_SUPPORT_EXT (0x80000), so upstream
  used the plain `vdec_h264_slice_vsi`. Forcing the extended path alone was not enough: the
  firmware's `vdec_h264_slice_info_ext` (ChromeOS 6.6 `vdec_h264_slice_info_ex`) has `reserved`
  *after* `crc[8]` (64 B) while upstream puts it before `vdec_fb_va` (56 B), shifting
  `h264_slice_params` by 8 B. `linux/kernel-25/0002-…extended-VSI…patch` does both (OR the
  bit in for `mediatek,mt8188-vcodec-dec`, move `reserved`). vcodec is =m, so only the module
  tree changed: linux-sunstone25-modules **7.2.3-2** (tar `936f801b…`), installed; Image
  unchanged. Compared every firmware-shared struct of h264/hevc/vp9/vp8/av1 between ChromeOS
  6.6 and upstream: identical except the h264 ext pair and the AV1 VSI tail (ChromeOS adds
  `tile_group` + `reservd[4]`; the driver logs "remote vsi size 0x1d68 mismatch! expected
  0xd50" and carries on; AV1 still decodes correctly).
* **Results** (gst-launch, v4l2sl*dec, 1 s-ish for 300 frames of 1080p H.264 to fakesink, no
  IOMMU faults, GPU/desktop unaffected): H.264 1080p/720p, HEVC 1080p/736p/720p, VP9 720p,
  AV1 720p all produce full-length output. Raw MM21 frames dumped
  (`video/x-raw,format=NV12_16L32S ! filesink`) and detiled on the PC with
  `tools/detile-mm21.py` are **bit-exact (PSNR inf) against ffmpeg's software decode** for
  H.264 1080p, HEVC 720p, VP9 720p and AV1 720p. GStreamer 1.28.8's `videoconvert` from
  NV12_16L32S is wrong (16-29 dB, vertically squeezed picture with a band at the bottom, even
  for padding-free 720p H.264), so the picture must leave the decoder as DMABUF to something
  that understands the tiles (or a fixed converter); that is the next presentation step.
  Test clips: /tmp/test*.mp4|webm on the tablet (testsrc2, x264/x265/libvpx/svt-av1 from
  the PC); references in the PC scratchpad.
* Build gotcha: `make O=../build25 M=drivers/…` puts the .ko files in the *source* tree
  (`_k20/src/drivers/media/…`), not in build25; the first two "experiments" pushed stale
  modules from build25. The packaged tree comes from a full `make Image modules` +
  modules_install (stage25b).
* Lab modules kept: sunstone_smc_probe, sunstone_iommu_peek, sunstone_ptwalk (scan=1 reports
  the mapped run below a fault). Decoder debug knobs: /sys/kernel/debug/vcodec-dec/
  (mtk_vcodec_dbg, mtk_v4l2_dbg_level) but the prints are dev_dbg and need DEBUG; the
  dev_info experiment prints are not in the shipped modules.

## 50. Video playback: GStreamer's padded-size bug fixed, 1080p on the glass (2026-10-12)

* The converter is innocent: GStreamer on the PC *and* on the tablet converts the dumped raw
  MM21 frame bit-exactly (`rawvideoparse format=nv12-16l32s`, height 720 or 736). A pad
  probe (python-gobject, `/tmp/probe.py`) on videoconvert's sink showed the real cause: the
  decoder's buffers carry a GstVideoMeta of **1280x768** (the driver's padded V4L2 format,
  2 planes 983040 + 491520, tile stride 0x180050 = 80 x 24 tiles) while the caps say 1280x720.
  `videoconvert` is videoconvertscale since 1.24 and treats the larger meta as a picture to
  *scale* to the caps: hence the squeeze (768→720 = 6.7 %, 1088→1080 = 0.7 % for the 29 dB
  H.264 case) and the padding rows as a band at the bottom. Not a stride/detile problem.
* Fix (`packaging/gst-v4l2codecs-sunstone/0001-…patch`, gst-plugins-bad 1.28.8
  sys/v4l2codecs): the pool gets the display size from each codec element
  (`gst_v4l2_codec_pool_set_display_size`, called after `gst_v4l2_codec_pool_new` in h264,
  h265, vp8, vp9, av1, mpeg2) and sets the meta width/height from it; strides/offsets stay the
  padded layout. The pool has no config caps (the elements never set one), so a set_config
  hook alone did nothing. Built only the v4l2codecs plugin natively (meson
  `-Dauto_features=disabled -Dv4l2codecs=enabled`, ~3 min), installed over
  `/usr/lib/gstreamer-1.0/libgstv4l2codecs.so` (`.pacman` backup). Gotcha: a stale
  incremental build produced a plugin that segfaulted in dlopen and got blacklisted; a
  `ninja -t clean` rebuild loads fine (RUNPATH to the in-tree libgstcodecs falls back to the
  system one).
* Verified: HEVC 720p, H.264 1080p and VP9 720p through `v4l2sl*dec ! videoconvert` are now
  **bit-exact** (PSNR inf) against ffmpeg. Meta reads 1280x720.
* On the glass (in-session, `playbin3 … waylandsink`): playbin3 autoplugs `v4l2slh264dec`
  (rank primary+1); the 1080p30 test clip plays at full rate (rendered 196 / dropped 2 over
  ~7 s), gst-launch at ~95-100 % of one core (software detile in videoconvert + shm upload;
  the decoder itself is idle-cheap), Hyprland ~14 %. Screenshot checked: correct picture.
* Players: GStreamer-based ones work out of the box (gst-play-1.0, playbin). mpv/ffmpeg have
  no V4L2 stateless (request API) path in the Arch ARM builds; Chromium/Firefox have no V4L2
  route on desktop Linux. Zero-copy (DMABUF with the MediaTek tile modifier into the
  compositor or GL) would need Panfrost/Hyprland support for that modifier, or the MDP3
  hardware converter (DT: GCE mailboxes still disabled because the vendor tree has a secure
  GCE at the same address) — both are later work.
* **1080p60 and the GL path (later that day).** A real clip (Big Buck Bunny 1080p60, 5 MB
  sample, /tmp on the tablet) through `videoconvert ! waylandsink` drops most frames
  (rendered 11 / dropped 199; `n-threads=4` gets 301/24 at 260 % CPU): the software detile is
  the bottleneck, not the decoder. GStreamer's **glcolorconvert detiles NV12_16L32S in a
  shader**, so `v4l2slh264dec ! glupload ! glcolorconvert ! glimagesink` plays 1080p60 with
  **580 rendered / 0 dropped at 13 % CPU** (Panfrost does the work), and playbin3's default
  sink choice on this desktop is already glimagesink (18 %). gst-play-1.0 therefore just
  works. Clapper 0.10 (GTK4, gst-plugin-gtk4) installed: plays the clip at ~19 % CPU,
  full-screen picture correct (screenshots play-gl.png, clapper.png in the PC scratchpad).
  Hardware decode is now the default for every GStreamer-based app on the tablet.
