# GPU stage on our DT: mainline panfrost, Mali-G57 MC2 (research notes, 2026-10-08)

Host-only work. Nothing was flashed, nobody touched the tablet, and no repo file was edited.
Paths: `K` = `~/AI/_k20/src` (kernel #20a source), `R` = `.`,
`S` = the session scratchpad. `[V]` = verified by reading code or data. `[I]` = inferred.

## 0. Recommendation

Use the mainline compatible for the 2-core die, **`"mediatek,mt8370-mali", "arm,mali-valhall-jm"`**,
with `power-domains = MFG2, MFG3`. Add `mali-supply = vproc2`, enable `&mfgcfg`, and give the GPU **one
OPP: 390 MHz at 750 mV**. That is the rail's current voltage, and it is the clock the GPU ran at on the
vendor DT. Make vproc2 and vsram_others `regulator-always-on` and give them no voltage range, so the
kernel can neither switch these rails nor change their voltage. Drop the speed-bin nvmem for this
boot. Kernel #20a works as it is: there is no shim, no runtime overlay, and nothing in the rootfs to
add for the GPU itself. The fragment is in `gpu/gpu-fragment.dtsi`.

## 1. What mainline panfrost needs for the MediaTek compatibles  [V]

`K/drivers/gpu/drm/panfrost/panfrost_drv.c`:
* `default_supplies = { "mali", NULL }` (1073). `mediatek_pm_domains = core0..core4` (1094).
* `mediatek_mt8188_data` (1128-1135): 1 supply "mali", `num_pm_domains = 3`, `GPU_PM_CLK_DIS |
  GPU_PM_VREG_OFF`, `GPU_QUIRK_FORCE_AARCH64_PGTABLE`.
* `mediatek_mt8370_data` (1161-1168): **identical except `num_pm_domains = 2`**. Match table: 1201.
* `amazon_sunstone_mali_data` (1142-1150), matched by `"mediatek,mali"` / `"arm,mali-valhall"`: this is
  #20's vendor-DT path. It cannot match our node.
* The legacy `"sram"` supply exists only for `mediatek,mt8183-mali` (1103-1110). The binding forbids
  `sram-supply` for every other compatible (`K/Documentation/devicetree/bindings/gpu/arm,mali-bifrost.yaml`
  186-208). It allows mt8370 with exactly two domains named core0/core1 (230-243). mt8370 is listed at 48.

`K/drivers/gpu/drm/panfrost/panfrost_device.c`:
* `panfrost_pm_domain_init` (438-521): it counts `power-domains` and **fails with -EINVAL when the count
  differs from `num_pm_domains`** (460-464, "Incorrect number of power domains: %d provided, %d
  needed"). So `mt8188-mali` with two domains does not probe, and `mt8370-mali` with two does.
* Order in `panfrost_device_init` (530+): PDs, then the kmsg dump (560, #20 only), reset, clock (568),
  devfreq (574), regulator only when there is no OPP table (583), ioremap, `gpu_init`.
* `panfrost_devfreq.c`: speed-bin nvmem (94-116; only -ENOENT/-EOPNOTSUPP are tolerated), OPP regulators
  (141-151), `devm_pm_opp_of_add_table` (155), where -ENODEV means continue without devfreq,
  `dev_pm_opp_set_opp` at init (188), and the cooling device (219).
* `GPU_PM_VREG_OFF`/`GPU_PM_CLK_DIS` act only in system suspend/resume (825-882), not in runtime PM.

What `K/arch/arm64/boot/dts/mediatek/mt8188.dtsi` provides. It is byte-identical to
`R/linux/upstream/.../mt8188.dtsi` (diffed).
* `gpu: gpu@13000000` (2227-2245): `mediatek,mt8188-mali`, `clocks = <&mfgcfg CLK_MFGCFG_BG3D>`, IRQs
  job/mmu/gpu (lowercase), `nvmem-cells = <&gpu_speedbin>`, `operating-points-v2 = <&gpu_opp_table>`,
  `power-domains = MFG2, MFG3, MFG4`, names core0..2, `#cooling-cells`, **status disabled**. No supply.
* `gpu_opp_table` (343-446): 390 MHz/575 mV ... 880 MHz/750 mV, all with `opp-supported-hw = 0xff`;
  915/950 MHz exist three times each for bin masks 0x8f / 0x30 / 0x70.
* `gpu_speedbin: gpu-speedbin@581 { reg = <0x581 1>; bits = <0 3>; }` (2213-2216), under the
  `mediatek,mt8188-efuse` node (2199). `K/drivers/nvmem/mtk-efuse.c` 36-59 post-processes a cell named
  gpu-speedbin to `BIT(val)`, so the OPP mask test is `opp-supported-hw & BIT(bin)`.
* `mfgcfg: clock-controller@13fbf000` (2247-2251) has no `power-domains`. Our board disables it
  (`R/linux/arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dts:584`).
* gpu-thermal / gpu1-thermal zones use `&gpu` as their cooling device (718-780).

Upstream bug, found by reading code (not reported): for bins 4 and 5, both the 0x30 and the 0x70
entries match. The OPP core then sees a duplicate frequency with a different voltage,
`_opp_is_duplicate` returns -EEXIST (`K/drivers/opp/core.c:2045-2046`), and `_of_add_opp_table_v2`
aborts the whole table (`K/drivers/opp/of.c:975-980`). On such a unit, the stock table makes devfreq,
and so the panfrost probe, fail. That is another reason to use our own table.

## 2. MFG domain chain and the MFG4 finding

`mt8188.dtsi` 1008-1038 and `K/drivers/pmdomain/mediatek/mt8188-pm-domains.h` 22-103:
`mfg0` (KEEP_DEFAULT_OFF | DOMAIN_SUPPLY) -> `mfg1` (KEEP_DEFAULT_OFF | DOMAIN_SUPPLY, clocks `mfg` =
MFGPLL and `alt` = top_mfg_core_tmp, 6-step infracfg bus protection) -> `mfg2`, `mfg3`, `mfg4`
(KEEP_DEFAULT_OFF, SRAM PDN bit 8 / ack bit 12). The board already wires `mfg0` to vproc2 and `mfg1` to
vsram_others (board 514-520), as the vendor tree does for mfg0 (`S/merged-v2C.dts:1356-1362`,
`domain-supply = <0xfb>` = vproc2) and as mt8188-geralt (532-538) and genio (`mt8390-genio-common.dtsi`
606-612) do.

**MFG4 is real hardware, not a kernel bug.** [V for the data, I for the cause]
* Fire OS kbase: `GPU identified as 0x3 arch 9.0.9`. Fire OS gpuinfo: `Mali-G57 2 cores r0p0 0x9093`
  (`R/docs/lab-log.md:1943`). Panfrost on the vendor DT: `Mali-G57 MC2`.
* Powering MFG4 times out: `pm_runtime_get_sync on stock PD core2 failed: -110` (lab-log 1932). Core0
  and core1 power up on the same boot.
* **Correction to DTB-PORT §2.6 and CHECKPOINT-20260922 §1 gate 4.** The "redundant
  device_link_add" was not redundant. `genpd_dev_pm_attach_by_id` creates no device link
  (`K/drivers/pmdomain/core.c:3490-3530`). `device_link_add(..., DL_FLAG_RPM_ACTIVE)` returns NULL
  when `pm_runtime_get_sync(supplier)` fails (`K/drivers/base/core.c:814-818`). The logged failure was
  `genpd:2:13000000.mali` (lab-log 1798), and index 2 is MFG4. So on the vendor DT the shim powered
  MFG2 and MFG3, swallowed MFG4's -110 through its "continue", and ran on two cores. This is the same
  finding, seen through a different call.
* Mainline already describes this die: `mt8370.dtsi` 62-75 ("the GPU is the same as MT8188, but with
  one of the cores fused out") overrides `&gpu` with `mediatek,mt8370-mali` and MFG2+MFG3. Sunstone's
  MT8188JV/A GPU behaves the same way. Panfrost reads the core count from SHADER_PRESENT, so `MC2`
  confirms the description.
* The speed bin does not encode the core count. 0x581 bits 0-2 hold a value from 0 to 7. Mainline's
  masks: 0x8f = bins 0-3 and 7 (915 MHz at 775 mV, 950 MHz at 800 mV), 0x30 = bins 4-5, 0x70 =
  bins 4-6. **The value cannot be predicted from the vendor data.** The vendor reads three 32-bit
  "segment" words from its devinfo copy (`gpu_efuse0/1/2` at devinfo 0x0c / 0x18 / 0x118,
  `S/merged-v2C.dts:4248-4262`), which read 0x18400000 / 0x00000800 / 0x089c0600
  (`R/docs/lab/mali-probe-fos-2026-09-07.txt:44-46`). That devinfo space is not the efuse MMIO layout
  (see the LVTS 0x1ac/0x1bc note). So: expect 0..7, read `/sys/bus/nvmem/devices/<mtk-efuse>/nvmem`
  byte 0x581 and mask it with 7 (read-only), and treat 4 or 5 as "the stock table will not load" (see
  above). Stage 1 does not depend on it.

## 3. Supplies, voltages, DVFS

Vendor (`S/merged-v2C.dts`):
* `gpufreq { vgpu-supply = <0xfb>; vsram_gpu-supply = <0x10c>; power-domains = MFG2, MFG3, MFG4; }`
  (6946-6957). `mali@13000000` has only `ged-supply` (4278-4286).
* 0xfb = `buck_vproc2`: 400000-1193750 uV, ramp 7500 uV/us (2315-2323).
* 0x10c = `ldo_vsram_others`: 500000-1293750 uV, ramp 5000 uV/us (2461-2469).
* `opp-table0` (6958+), decoded: 950 MHz at 800 mV, 915/775, 880/750, 835/731.25, 790/712.5, 760/700,
  730/687.5, 700/675, 670/662.5, 640/650, 598/637.5, 556/625, 515/612.5, 473/600, 431/587.5,
  390/575. This is the same as mainline's table for bins 0-3 and 7.
* Mainline boards: geralt `mali-supply = vproc2` (441-443), and vproc2 "ppvar_dvdd_vgpu" 550-800 mV
  coupled with vsram_others "pp0850_dvdd_sram_gpu" 750-800 mV, max-spread 6250 (602-632). Genio uses
  the same pattern (684-714).
* Our read-back: vproc2 on at 0.750 V, vsram_others on at 0.850 V (CHECKPOINT-20261008 §10).

How the regulator core treats our nodes. [V] `K/drivers/regulator/`:
* `of_regulator.c:105-107`: CHANGE_VOLTAGE only when min != max. `132-134`: **every node without
  `regulator-always-on` gets CHANGE_STATUS**. So today's named-only vproc2 and vsram_others can be
  switched off. Earlier notes said "Linux can read but not switch"; that holds only for rails with
  no node.
* `core.c:3162-3166`: enabling a rail that is already on needs no permission and writes nothing.
  `3254-3297`: the last disable writes only with CHANGE_STATUS, and never when always-on is set.
  `4076-4078`: without CHANGE_VOLTAGE, a voltage request succeeds only if the current voltage is
  inside it, and nothing is written. Otherwise it returns -EPERM.
* `K/drivers/soc/mediatek/mtk-regulator-coupler.c:120,149-152`: the coupler only attaches to coupled
  regulators named "*vgpu*"/"*sram*". Ours are not coupled, so it stays out of the picture.

**Stage 1 (the fragment): no DVFS, one OPP at 390 MHz / 750 mV.**
* Voltage: 750 mV is what the rail already reads. It is inside the vendor range (400-1193.75) and the
  mainline range (550-800), and it is the vendor's 880 MHz point. At 390 MHz this is 175 mV of
  overvolt, which is the safe direction.
* `dev_pm_opp_set_opp` asks for exactly 750000. The rail has no voltage permission, so the core
  accepts the request without writing. Any other read-back makes the probe fail cleanly with -EPERM
  ("Couldn't set recommended OPP").
* Clock: 390 MHz is the rate the vendor-DT runs reported (`clock rate = 390000000`, same LK). The set
  goes through `mfgcfg_bg3d` -> `mfg_ck_fast_ref` -> `mfgpll` (all CLK_SET_RATE_PARENT:
  `clk-mt8188-mfg.c:20-26`, `clk-mt8188-topckgen.c:946-948,1306-1316`). It is most likely a no-op.
* vproc2 and vsram_others get `regulator-always-on`. Both are on, so registration writes nothing, and
  neither can be switched off afterwards.
* Why not drop the OPP table entirely? Without it, panfrost runs at whatever rate the clock happens to
  have, and the cooling device is never registered. The single OPP pins a known rate and costs no
  voltage write. Both choices are equally safe for the rail.

**Stage 2 (DVFS, later; a proposal, not in the fragment)**:
```
&mt6359_vproc2_buck_reg {            /* keep always-on; grant voltage change only */
	regulator-min-microvolt = <575000>;
	regulator-max-microvolt = <750000>;  /* registration: 750000 is inside the range, no write */
	regulator-always-on;
};
&mt6359_vsram_others_ldo_reg {        /* frozen at the read-back */
	regulator-min-microvolt = <850000>;
	regulator-max-microvolt = <850000>;
	regulator-always-on;
};
/* the OPP table: mainline's 390..880 MHz entries (575..750 mV, all 0xff), no 915/950 */
```
With vgpu capped at 750 mV, vsram stays at or above vgpu + 100 mV at every OPP, so no coupler is
needed and vsram never moves. [I] What the vendor gpufreq does to vsram at low OPPs is unknown. It
might lower vsram, but the board has run at 0.85 V vsram under LK since power-on, so holding it there
is the conservative choice. Before stage 2, read the speed bin and watch thermals at 880 MHz.

## 4. Kernel config and patches

`~/AI/_k20/build/.config`: DRM_PANFROST=y (5968), PM_DEVFREQ=y and
DEVFREQ_GOV_SIMPLE_ONDEMAND=y (8377/8382), DEVFREQ_THERMAL=y (4623), PM_OPP=y (9562),
IOMMU_IO_PGTABLE_LPAE=y (8004), DRM_GEM_SHMEM_HELPER/DRM_SCHED=y, PM_GENERIC_DOMAINS_OF=y,
MTK_SCPSYS_PM_DOMAINS=y, COMMON_CLK_MT8188_MFGCFG=y (7560), NVMEM_MTK_EFUSE=y, REGULATOR_MT6359=y,
MTK_REGULATOR_COUPLER=y. **No config gaps.** DRM_PANTHOR is not needed: panfrost handles Valhall JM.

There is no kernel patch to write. The #20a panfrost diff
(`R/linux/kernel-20/k20a-tree-vs-v7.2.3.patch:1280-1800`) still runs these hunks on our DT:
* uppercase IRQ-name fallback: harmless, because the lowercase names are found first;
* `pm_runtime_get_sync` on each PD virtual device, and the link without `DL_FLAG_RPM_ACTIVE`: works with
  two domains. Side effect: the get is never released until unbind, so MFG0..3 stay on for the whole
  uptime and the GPU never power-gates. That is acceptable, and even welcome, for the first GPU boot;
* **`sunstone_kmsg_dump_now()` after the PD init** (panfrost_device.c:560): it writes 256 KiB of
  kmsg to the eMMC partition labelled "cache" (p24) on every probe attempt, including deferred
  retries. This already happened on every vendor-DT boot. It is harmless, but it is an eMMC write
  from a GPU probe.

Durable follow-up (#21): revert all of #20's panfrost hunks. With the mt8370 compatible, stock 7.2.3
panfrost is correct for our DT. Stock `DL_FLAG_RPM_ACTIVE` succeeds with two domains, and runtime PM
then really power-gates MFG0..3. With always-on rails that cycles only the MTCMOS switches, never the
bucks. Keep the vendor-DT data only if the vendor DT must stay bootable.

Rootfs: `panfrost_sunstone.ko` has modaliases for `arm,mali-valhall-jm` and `mediatek,mt8370-mali`
(its `.mod.c`). If the built-in panfrost ever fails or defers, udev could load the shim, and the shim
could take the device. Add `/etc/modprobe.d/...: blacklist panfrost_sunstone` (and
`sunstone_gpu_fix`). `sunstone-vendor-dt-modules.service` uses an explicit `modprobe -a`, which ignores
the blacklist, so vendor-DT boots keep working.

## 5. Risks, failure signatures, success signs

Risks:
* **Voltage**: none from this stage. Nothing can write vproc2 or vsram_others: there is no range,
  always-on is set, and the OPP equals the read-back. The 390 MHz clock is the vendor-DT rate.
* **MFG power-on is a first under our DT**: MFG1's bus protection and its MFGPLL/mfg_core_tmp
  clocks. The vendor DT used the same mainline scpsys driver and the same domains, and it worked.
* **The 0030/0031 hang history (2026-09-07)**: the boot went USB-dark after the PD get, when the GPU
  was touched with its clock not running. On our DT the clock is a real DT clock, enabled before any
  GPU register access. [I] The hang does not recur.
* **mfgcfg sits inside the MFG domain**. With the domains off, `clk_summary` in debugfs or
  `clk_disable_unused` would read it unpowered. `clk_ignore_unused` stays on the cmdline (dtbo
  bootargs_ext), and #20a keeps MFG on once panfrost has probed.
* **DRM card numbering**: two built-in DRM drivers. Panfrost may take card0 and push the DSI to card1.
  Anything that hardcodes `/dev/dri/card0` for the panel should use by-path names.
* **LK**: the change only adds an OPP node, overrides properties on existing nodes and flips two
  statuses. LK's merged-DT size (212870 B) is far below 512 KiB. LK's GPU strings
  (`mali@13000000`, `gpu_efuse*`, `buck_vproc2`) come from its embedded copy of the vendor DT
  (`lk_main_dtb`). No LK step that reads the kernel DT is known to touch `/soc/gpu` [I, consistent
  with CHECKPOINT-20261008 §6]. Vendor dtbo labels such as `mfg0`, `gpufreq`, `mt6359_vproc2_reg` and
  `mali` resolve into the sink.

Failure signatures (dmesg / debugfs):
* `Incorrect number of power domains: 3 provided, 2 needed` (or 2/3): the compatible and the domain
  list do not match.
* `13000000.gpu` stuck in `/sys/kernel/debug/devices_deferred`: mfgcfg is still disabled (clk), the
  pwrap/PMIC is not up (mali-supply), or spm has not probed.
* `sunstone: pm_runtime_get_sync on stock PD core0|core1 failed: -110`: MFG2/3 (or MFG1/0) do not
  power up. Stop and collect `pm_genpd_summary`.
* `Couldn't set recommended OPP` (plus a regulator -EPERM): vproc2 does not read 750000. Check
  `/sys/class/regulator/*` for name vproc2, microvolts.
* `gpu soft reset timed out, attempting hard reset` / `gpu hard reset timed out`: GPU not powered or
  not clocked.
* A silent hang right after `sunstone: kmsg dump after PD get, before clk init`: an unclocked or
  unpowered access. ramoops is in the pstore region, and the cache-partition dump holds the log up to
  that line.
* Later, under load: `gpu sched timeout`, `js fault`, MMU faults. Suspect stability (voltage/clock)
  only after ruling out Mesa.

Success signs:
* `sunstone: powered stock PD core0 ...` and `... core1 ...` (#20a only), then
  `panfrost 13000000.gpu: clock rate = 390000000`,
  `mali-g57 id 0x9093 major 0x0 minor 0x0 status 0x0`, `shader_present=0x...` with two bits set, and
  `[drm] Initialized panfrost ... for 13000000.gpu on minor N`.
* `/dev/dri/renderD128` exists. `pm_genpd_summary` shows mfg0..mfg3 on and mfg4 off.
  `/sys/class/devfreq/13000000.gpu/cur_freq` = 390000000. vproc2 reads 750000, enabled.
* `R/docs/lab/work/gles_smoke.c` (GBM on renderD128, surfaceless EGL, FBO clear + readback) prints
  `GL_RENDERER=Mali-G57 MC2 (Panfrost)` and `GLES2_SMOKE: PASS`. Then aquamarine finds the render node
  and Hyprland starts on GLES 3.0, as on 2026-09-26. The desktop units are still gated off on our DT
  and need ungating.

## 6. Compile check (host, scratchpad only)

* `gpu/mt8188-amazon-sunstone.board.dts` is the current board file. Its sha256 at copy time was
  `94982f4f...4bc73ce`.
* `gpu/sunstone-gpu.dts` = the board file + `#include "gpu-fragment.dtsi"`.
* `gpu/build-copy.sh` is `tools/build-sunstone-dtb.sh` changed in three ways: ROOT is the repo,
  `KSRC` defaults to the #20a source (its `mt8188.dtsi` is identical to the #19 tree's), and `DTS` and
  `OUT_DIR` are required arguments. The repo's tools (add-dtbo-sink, mk-vendor-boot, lk-dt-check
  against `p10-touch3.img`) are only read. Outputs go to `gpu/out-base` and `gpu/out-gpu`.
* Results: the baseline and the GPU build both **PASS** `lk-dt-check.py`, with every check `ok`. The
  dtbo applies (GPU build: 212870 B), root 2+2, /chosen/bootargs, apusys_rv disabled,
  /reserved-memory with 6 children checked against 14 LK regions.
  p22 test images: base `7fdfef30...`, gpu `0f71dfd8...`. They are not for flashing: real delivery
  is the v2 boot.img through `tools/stage-v2-dtb.sh`.
* dtc warnings: 1 in both builds (the existing `/memory` unit-address warning). There are none from
  the fragment.
* Kernel view (`out-gpu/kernel-view.dtb`): gpu `mediatek,mt8370-mali arm,mali-valhall-jm`,
  power-domains `<spm 2>, <spm 3>`, names core0/core1, `mali-supply` -> buck_vproc2,
  `operating-points-v2` -> `/opp-table-gpu-sunstone` (390000000 Hz, 750000 uV), no nvmem-cells,
  status okay. mfgcfg is okay. buck_vproc2 and ldo_vsram_others are `regulator-always-on`.
