# Sunstone display + touch on our own DT: staged plan

Host-side research only. Nothing was flashed and nothing ran on the tablet. Repo files are untouched.

Paths:
* A = .
* K = ~/AI/_k20/src (kernel #20a tree)
* KB = ~/AI/_k20/build/.config

Labels: **[V]** = checked in a file or by a build here. **[I]** = inference.

## Files in this directory

| file | boot | content |
|---|---|---|
| `D1-mm-power.dtsi` | D1 | clock providers for every power domain, SMI (larb0/1 + both commons), vdo/vpp IOMMU |
| `D2-dsi-panel.dtsi` | D2 | display pipeline (graph), vdosys1 blocks, DSI0 + D-PHY, panel node, avdd/avee/bl-en GPIO regulators, VRF18, disp_pwm0, i2c3 + LP8556; drops the GPIO25 hog |
| `D2x-no-iommu.dtsi` | D2 fallback | drops `iommus` from the display blocks and disables both IOMMUs (how the vendor-DT boots ran) |
| `D3-touch.dtsi` | D3 | i2c0 + `hid-over-i2c` at 0x01, descriptor at 0x0000, IRQ GPIO6 level-low, VRF18, `panel = <&panel>` (follower) |
| `D4-gce.dtsi` | optional D4 | gce0/gce1 |
| `build/` | | `board-base.dts` (copy of A/linux/arch/.../mt8188-amazon-sunstone.dts), `build-sunstone-dtb.sh` (copy; ROOT pinned to A, KSRC defaults to K, DTS taken from the env), `sunstone-D*.dts` (board + `#include` of the fragments), `out-*/` |

Rebuild one stage:
```
cd build; DTS=$PWD/sunstone-D2.dts bash build-sunstone-dtb.sh $PWD/out-D2
```
Each fragment goes after the board file's last line, in order D1, D2, [D2x], D3, [D4].

## Build and LK checker results [V]

| tree | base DTB | merged with dtbo3 | `lk-dt-check.py` | dtc warnings |
|---|---|---|---|---|
| D1 | 82198 B | 210352 B | PASS (p10-touch3 and stock undo-kit/dtbo.img) | none |
| D1+D2 | 84344 B | 212498 B | PASS | none |
| D1+D2+D3 | 84828 B | 212982 B | PASS | none |
| all (D1+D2+D2x+D3+D4) | 84600 B | 212754 B | PASS | none |

* Every merged tree stays under 512 KiB.
* In the kernel view, the D1 nodes are `okay` and gce/mutex/dsi are still disabled. D2 has no `lcm-enable` hog.
* p22 images: D1 `82aa972b…`, D2 `2c714c48…`. These are only by-products of the checker; delivery stays the v2 boot.img through `tools/stage-v2-dtb.sh`.

What the checker does not model [I]: LK's late "set dsi panel index to dtb" step (A/docs/lab/lk-logs/lk-log-v2C-20261008.txt:691). It fails today, non-fatally. With D2 a `dsi@1c008000`/panel node exists, so LK may now find the node it looks for and set a property. CHECKPOINT-20261008 §6 classes this step non-fatal from the disassembly. Watch for a new `rst from: lk` (preloader in a loop every ~18.7 s); see the recovery path in §5.

## 1. Why the power controller fails now, and what D1 changes [V]

* `of_clk_get()` on a *disabled* provider returns -ENOENT (K/drivers/clk/clk.c:5255). That is today's failure at `power-domain@15` (VPPSYS0, 19 vppsys0 clocks, K/arch/arm64/boot/dts/mediatek/mt8188.dtsi:1041-1083).
* VPPSYS0 is a top-level domain. Patch 0021 (A/linux/patches/0021-scpsys-sunstone-skip-non-mfg-subdomain.patch) only skips failing *sub*domains, so the whole probe aborts.
* The spm subtree (mt8188.dtsi:1000-1320) references these clock providers: vppsys0 (19 clocks), vdosys0 (7), vppsys1 (4), vdosys1 (3), vencsys (4), camsys (7) + rawa/rawb/yuva/yuvb, wpesys (2), vdecsys_soc, vdecsys, adsp_audio26m, plus topckgen/apmixedsys/pericfg_ao, which are already up.
  * D1 enables all of them, so the probe can complete with no sunstone patch.
  * None of these clock-controller nodes has `power-domains`, so there is no probe cycle.
  * All are built in: `COMMON_CLK_MT8188_*=y` (KB:7554-7565).
* Domains that are not `KEEP_DEFAULT_OFF` are powered on at spm probe (K/drivers/pmdomain/mediatek/mt8188-pm-domains.h): VPPSYS0, VDOSYS0, VPPSYS1, VDOSYS1, and ADSP_AO/ADSP_INFRA (ALWAYS_ON).
* vppsys0/vdosys0/vdosys1 are mmsys syscons. `mtk-mmsys` registers the clock child (`clk-mt8188-vpp0/vdo0/vdo1`) and a `mediatek-drm` child (K/drivers/soc/mediatek/mtk-mmsys.c:86-111, 470-472). Probe writes no registers.
* Enabled devices that consume spm domains:
  * D1: only the SMI/IOMMU nodes (VPPSYS0 0x0f, VDOSYS0 0x10).
  * D2: the display blocks (VDOSYS0) and the vdosys1 blocks (VDOSYS1 0x11).
  * eMMC, USB, WiFi, LVTS and pwrap consume none, so a domain problem cannot take them down through genpd.

## 2. Display: hardware facts

From the vendor dtbo3, the merged v2-C tree and the LK log:
* **Panel:** vendor node `panel@2` `panel,nt36523b_wuxga_dsi_vdo` under `disp_dsi0@1c008000` (merged-v2C.dts:6052-6071; A/docs/lab/dtb/dtbo-dtbo3-id00000003.dtb.dts:959-968). LK: "It's nt36523n IC", "lcm init nt36523n tg inx", `nt36523b_wuxga_dsi_vdo_drv` (lk-log:198, 358, 435).
  * GPIOs, all with flag 0 (active-high):
    * enable GPIO25
    * leden GPIO144
    * avdd GPIO130
    * avee GPIO129
    * ctp-rst GPIO5 (also the touch reset)
  * `pp1800-supply` = MT6359 `ldo_vrf18` 1.8 V (merged-v2C.dts:2577-2582).
  * Pins: `panel_pins_default` = GPIO25/144/130/129/5 as GPIO. `te_pins_default` = GPIO26 func1 (DSI_TE), input (merged-v2C.dts:620-640).
* **Mode, variant 0 `nt36523n_tg_inx`:** 1200x2000 portrait, 167112 kHz, hfp/hsa/hbp 34/8/24, vfp/vsa/vbp 30/1/169, 4 lanes, RGB888, video burst, 143x235 mm (A/linux/sunstone-mods/panel_pwr_nt36523b/panel_pwr_nt36523b.c:189-196, 903-913).
  * The driver sends the full 341-write DCS table itself (`panel_init_data.h`). It does not depend on LK's init.
  * MADCTL is ignored by the panel. Landscape comes from the DRM panel orientation `LEFT_UP` (`rotation = <270>`) plus a compositor transform (CHECKPOINT-20260920-display-orientation.md).
* **Bias:** `bias_ic@3e` "lcm_bias" on i2c3 (0x11282000; merged-v2C.dts:3637-3640).
  * LK detects a TPS65132-like part ("tps65123syffr") and writes 0x02=0x82, 0x03=0x5b, 0x00=0x14, 0x01=0x14 (lk-log:212-213, 336-339). On a TPS65132, 0x00/0x01 = 0x14 means +/-6.0 V.
  * Its I2C NACKs while ENP/ENN (GPIO130/129) are low (lk-log:199-210; panel_pwr_nt36523b.c:368).
* **Backlight:** `lp8556@2c` on i2c3. The other SKUs are mp3314@28 and sy7758@2e.
  * LK's writes NACK while leden is low (lk-log:135-171).
  * Vendor on-settings: 0x01=0x80, 0x16=0x0f, 0xa0=0x13, 0xa1=0x5e, 0xa2=0x28, 0xa9=0x80 (panel_pwr_nt36523b.c:552-555). They are lost when the chip's EN drops (:709).
  * PWM: `disp_pwm0` at 0x1100e000, `pwms = <&disp_pwm0 0 500000>` (vendor-base.dts:5126-5138). Pin GPIO29 func1, output-high (merged-v2C.dts `pwm0default`).
* **i2c3 pins:** GPIO62/61 func1, `bias-pull-up = <0xcb>` = MTK_PULL_SET_RSEL_011 (merged-v2C.dts:567-572).
* **mediatek-drm needs vdosys1:**
  * The mt8188 vdosys0 data has `mmsys_dev_num = 2` (K/drivers/gpu/drm/mediatek/mtk_drm_drv.c:292-301). `mtk_drm_get_all_drm_priv()` (:374-432) creates the card only when both mmsys instances are bound.
  * On the vendor DT, vdosys1 never bound. `sunstone_drm_gate.ko` rewrote the count to 1 at runtime (sunstone_drm_gate.c:6-46).
  * D2 enables the vdosys1 blocks the mainline way (geralt). Their power domain now really exists (VDOSYS1, from D1).
  * The ext path is ovl_adaptor -> merge5 -> dp_intf1. dp_intf1 stays disabled, so `mtk_crtc_create()` returns "Not creating crtc … disabled or missing" (K/drivers/gpu/drm/mediatek/mtk_crtc.c:1039-1041) and only the DSI CRTC is created.
* **Earlier freeze:** CHECKPOINT-20260915-disp-dtbo.md §5. Dtbo `401a42fa` gave ethdr an empty power domain and the SoC froze in the kernel's display init. Rule: vdosys1/ethdr only after spm has shown VDOSYS1 probed. That is D1's job.
* **IOMMU:**
  * `ovl0 iommus = <&vdo_iommu M4U_PORT_L0_DISP_OVL0_RDMA0>`; `rdma0` is on `vpp_iommu` larb1 (mt8188.dtsi:2891-2930).
  * MT8188 larbs enable per-port MMU through a TF-A SMC, `MTK_SIP_KERNEL_IOMMU_CONTROL` / `IOMMU_ATF_CMD_CONFIG_SMI_LARB` (K/drivers/memory/mtk-smi.c:268-275, flag at :532).
  * On every vendor-DT boot both MM IOMMUs failed ("mtk-iommu: mm dts parse fail", A/docs/lab cache-kmsg logs). The working display therefore ran **without** an IOMMU, and that SMC has never run on this unit. Hence the D2x fallback.

## 3. Panel driver choice

* **Mainline drivers do not fit.**
  * K/drivers/gpu/drm/panel/panel-novatek-nt36523.c knows only Xiaomi elish (dual DSI 1600x2560) and Lenovo j606f (`lenovo,j606f-boe-nt36523w`, :1245-1253).
  * Its power model is one `vddio` regulator plus `reset-gpios` (:1172-1178), with no enable GPIO and no avdd/avee.
  * `CONFIG_DRM_PANEL_NOVATEK_NT36523=m` (KB:5895) is irrelevant until it gains a sunstone desc.
* **Short term (out of tree, accepted):** rework `panel_pwr_nt36523b` into a plain DT-bound DSI panel driver for the D2 node (`compatible = "amazon,sunstone-nt36523n-inx"` is a placeholder):
  * **Keep:** the variant-0 init table and mode; the power order pp1800, 3-5 ms, enable, 5 ms, avdd, 5 ms, avee, 7 ms, then reset 1/10 ms/0/2 ms/1/12 ms, then DCS; the DCS retries; `prepare_prev_first`.
  * **Map** to standard property names: `enable-gpios`, `reset-gpios` (GPIO5, active-low), `pp1800-supply`, `avdd-supply`, `avee-supply`, `backlight`, `rotation`.
  * **Drop:**
    * the `drm=`/`seq=`/`variant=` module-parameter modes
    * the `sku_other` stub binding of panel@0/panel@3 (only one panel node exists now)
    * `opt_line`
    * the leden handling (the bl-en regulator does it)
    * the bias I2C writes (the GPIO regulators do it; see risk R6)
    * the LP8556 I2C replay (lp855x does it)
    * `of_find_compatible_node("lcm_bias"/"lp8556")`
    * the orientation module parameter (use `rotation` and `drm_connector_set_orientation_from_panel` / `of_drm_get_panel_orientation`)
* **Long term (upstream):** either a new `desc` in panel-novatek-nt36523.c with optional enable GPIO + avdd/avee supplies, or a driver modelled on panel-himax-hx83102.c / panel-boe-tv101wum-nl6.c. Both already take exactly `enable-gpios` + `pp1800`/`avdd`/`avee` (geralt uses this set, mt8188-geralt.dtsi:290-301). A binding needs a real vendor,model string (the Innolux glass model number is unknown) [I].
* **Where to send the DCS init** (it matters for touch, §6). Either:
  * (a) in `prepare` (as today), or
  * (b) power and reset in `prepare`, DCS init in `enable`. This makes the touch follower power up between reset and display init, which is the order measured to make the controller scan (CHECKPOINT-20260928-1000-coldboot-touch-grok.md:34-36) [I].
  * Make it a module parameter for D3.

## 4. Patches: still needed on our DT?

| patch | what it does | on our DT |
|---|---|---|
| 0038 drm-mtk-dsi optional hs clock | `hs` clock optional | **unneeded**. Mainline dsi0 has `clocks = engine, digital, <&mipi_tx_config0>` (mt8188.dtsi:3081-3093); the vendor node had 5 cells against 3 names |
| 0039 phy mipi-dsi mt8188/mt8195 | adds mt8188/8195-mipi-tx to the table | **unneeded**. Mainline node is `"mediatek,mt8188-mipi-tx", "mediatek,mt8183-mipi-tx"` (mt8188.dtsi:2055-2063) |
| 0048 drm-mtk amazon mt8188 disp compatibles | single-string mt8188 component compatibles | **unneeded**. Every mainline node carries a fallback (ovl/rdma mt8195, color mt8173, ccorr/postmask mt8192, aal/dither mt8183, gamma mt8195) |
| 0049 clk imp_iic_wrap underscore compatibles | vendor spellings | **unneeded**. The dtsi uses `mediatek,mt8188-imp-iic-wrap-c` (mt8188.dtsi:1894), which is enabled by default |
| 0021 scpsys skip non-MFG subdomain | survive child-domain clock failures | **unneeded once D1 probes cleanly** (all providers present). Keep in #20a as a safety net until D1 is verified |
| 0037 clk-mtk pdev-name suffix match | binds `clk-mt8188-vdo0.N.auto` | **probably unneeded** [I]: `platform_match_id()` compares `pdev->name` (no `.N.auto`), and geralt works without it. Verify on a later kernel without it: `ls /sys/bus/platform/drivers/clk-mt8188-vdo0/` |
| 0036 devlink skip unbindable stub suppliers | | unrelated to display; it masks sink-node suppliers. Re-check once the vendor sink is gone |

Out-of-tree modules:

| module | after D2/D3 |
|---|---|
| `sunstone_drm_gate` | retire (vdosys1 binds) |
| `sunstone_pwr_fix`, `sunstone_vrf18_on` | retire. VRF18 is described and reads on at 1.8 V on our DT (CHECKPOINT-20261008 §10). The "VRF18 unwritable" finding used non-P register addresses |
| `sunstone_bl_i2c`, `sunstone_bl_brt`, `sunstone_bl_pwm` | retire (lp855x + pwm-mtk-disp; the dtsi already has the mt8183-disp-pwm fallback) |
| `sunstone_mt_fix` | test without it first (§6) |
| `sunstone_ctp_cmd` | diagnostic only |
| `panel_pwr_nt36523b` | stays, reworked (§3) |

Units: `sunstone-display-up`, `panel-pwr-rebind`, `sunstone-drm-gate-early` and `sunstone-mt-fix` stay gated off by `ConditionFirmware`. `gpio-shared-proxy` is not needed: GPIO5 and GPIO25 each have one DT consumer here.

## 5. Kernel config (KB = ~/AI/_k20/build/.config) [V]

| option | value | note |
|---|---|---|
| DRM, DRM_MEDIATEK | y (5693, 5822) | DP/HDMI off, fine |
| DRM_MIPI_DSI, DRM_PANEL, DRM_PANEL_BRIDGE, DRM_FBDEV_EMULATION | y | |
| PHY_MTK_MIPI_DSI | y (9334) | |
| MTK_MMSYS (mmsys + mutex), MTK_SMI, MTK_IOMMU, MTK_CMDQ(_MBOX) | y | |
| MTK_SCPSYS_PM_DOMAINS | y | |
| COMMON_CLK_MT8188_{VDOSYS,VPPSYS,VDECSYS,VENCSYS,CAMSYS,WPESYS,ADSP_AUDIO26M,IMP_IIC_WRAP,...} | y (7554-7565) | |
| I2C_MT65XX | y (3652) | |
| REGULATOR_FIXED_VOLTAGE, REGULATOR_MT6359 | y | |
| PWM, PWM_MTK_DISP | y, **m** (9141) | autoloads by OF modalias |
| BACKLIGHT_CLASS_DEVICE, BACKLIGHT_LP855X | **m**, **m** (6083, 6097) | fine as modules; the panel module must then also be m |
| REGULATOR_TPS65132 | m (5078) | only for the tps65132 variant (R6) |
| I2C_HID, I2C_HID_CORE, I2C_HID_OF | y, m, m (6263-6268) | |
| HID, HID_GENERIC, HID_MULTITOUCH | y, y, m (6207) | |
| CMA_SIZE_MBYTES | 32 (10351) | enough with the IOMMU; use `cma=128M` for D2x |
| HIDRAW | not set | set it (=m) to dump the touch descriptor with hid-decode (§6) |

Nothing must change to try D1/D2. Durable recommendations:
* `HIDRAW=m`.
* Optionally `PWM_MTK_DISP=y` and `BACKLIGHT_LP855X=y` (then `BACKLIGHT_CLASS_DEVICE=y`), so the backlight exists before the panel module loads.
* Ship the reworked panel module in-tree (or in the initramfs).

## 6. Touch (D3)

Facts [V]:
* Novatek NT36523N, HID over I2C, 0603:6E0C (CHECKPOINT-20260914-touch-attempt3.md:405-411).
* `i2c@11280000` = mainline `i2c0` (mt8188.dtsi:1852), address 0x01, `hid-descr-addr = 0` (dtbo3:3188-3197).
* IRQ GPIO6; level-low works (CHECKPOINT-20260913-touch-reset.md:103).
* Reset GPIO5, shared with the panel's `ctp-rst`.
* Powered by the panel (pp1800 + enable). The vendor driver warns "Touch poweron should NOT before LCM poweron".
* i2c0 pins GPIO56/55 func1, no pull.
* Mainline `i2c-hid-of` reads `hid-descr-addr`, `post-power-on-delay-ms`, `post-reset-deassert-delay-ms` and the supplies `vdd`/`vddl` (K/drivers/hid/i2c-hid/i2c-hid-of.c:94-122). The i2c-hid core supports `panel` followers (i2c-hid-core.c:1101, 1257).

D3 design:
* The panel owns GPIO5, so the touch node has no `reset-gpios`.
* `panel = <&panel>` makes i2c-hid power up and read the descriptor after each panel prepare. This replaces the unbind/rebind unit and the re-probe loop, and removes the shared-GPIO proxy.
* If the controller does not scan, switch the panel driver to "init in enable" (§3b), so the follower runs between reset and DCS init.
* If the descriptor reads back as garbage ("unknown main item tag 0x0"), raise `post-power-on-delay-ms` (the vendor waits up to ~1 s after reset; CHECKPOINT-20260924-2233-ctp-readiness.md:126).
* Binding note: `hid-over-i2c.yaml` has `additionalProperties: false`. That is fine here because no `reset-gpios` is used.

Multitouch:
* The "no ContactCount / not protocol A or B" diagnosis (CHECKPOINT-20260927-touch-slot-wall.md:58-80) used A/docs/lab/hid-rdesc.py. That script tests Contact Count as 0x06/0x09/0x26 instead of 0x54 and has other decode bugs, so the diagnosis is doubtful [I].
* Report 1 has 73 fields = 10x7+3. The native ABS mask includes ABS_MT_SLOT. So mainline `hid-multitouch` very likely already reports protocol B. The original blocker was the compositor (aquamarine), which went away with Hyprland 0.56.
* Order: (1) D3 with `sunstone_mt_fix` not loaded; check `evtest` and libinput on the raw `hid-over-i2c 0603:6E0C` node. (2) Only if that fails, decode the descriptor properly (HIDRAW + hid-decode). (3) Then a minimal `hid-multitouch` entry (`HID_DEVICE(BUS_I2C, HID_GROUP_MULTITOUCH_WIN_8, 0x0603, 0x6e0c)` with a fitting class or quirk), or a `report_fixup` to drop the unreadable Feature 0x03/0x0A. HID-BPF is not enabled.
* The "failed to fetch feature 3/10" lines are harmless warnings.
* The stylus collections come from `novatek,pen-support` firmware. Ignore them for now.

## 7. Boot plan, success signs, failure signatures

All boots: kernel #20a, same cmdline (keeps `clk_ignore_unused pd_ignore_unused regulator_ignore_unused`), DT from `tools/stage-v2-dtb.sh` with the fragment(s) appended to the board file. The rollback images are on the device (`/root/lab/boot-v2L.img` is the current baseline).

**D1: clocks + power domains + SMI/IOMMU**
* Success:
  * `dmesg | grep -i "power-controller\|scpsys\|mtk-pm"` shows no error.
  * `/sys/kernel/debug/pm_genpd/pm_genpd_summary` lists vppsys0, vdosys0, vppsys1, vdosys1, vdec*, venc, wpe, cam*, adsp*.
  * No "sunstone: skip subdomain" lines from 0021.
  * `clk-mt8188-vpp0/vdo0/vdo1/vpp1` bound.
  * `mtk-smi-common` / `mtk-smi-larb` / `mtk-iommu` bound (`/sys/class/iommu/`).
  * eMMC, WiFi, USB console and LVTS unchanged; the MFG domains still present.
* Expected noise: `mediatek-drm …: Failed to find disp-mutex node` for both mmsys (mutexes are off). A `mediatek-disp-ovl-adaptor` with nothing to bind.
* Failure signatures:
  * "failed to get clk at index N" for a provider (a clock child did not bind; with #20a, 0021 still saves subdomains).
  * A scpsys power-on timeout (`-ETIMEDOUT`) for VPPSYS1/VDOSYS1/ADSP_INFRA. To fall back, re-disable that domain's provider; 0021 then skips the subdomain.
  * A silent hang or a watchdog reset after the gadget appears means a bus hang while powering a domain. The watchdog is armed (31 s), so the unit resets on its own. Then roll back (Vol-Down through the loop -> p21 rescue, CHECKPOINT-20261008 §5).
* Must not change: the panel stays dark (hog). If VDOSYS0 is runtime-powered off when SMI/IOMMU idle, LK's scanout stops, which is invisible behind the hog [I].

**D2: pipeline + vdosys1 + DSI + panel + backlight**
* D2a (same DT, panel module not loaded yet; blacklist it):
  * vdosys1 blocks, ethdr, ovl-adaptor and DSI probe.
  * `mipi_tx` provider exists.
  * `lcm_avdd`/`lcm_avee`/`lcm_bl_en`/`vrf18` registered.
  * `lp855x 3-002c` probes and `/sys/class/backlight/lcd-backlight` exists. Its ROM writes are the first I2C test of the LP8556 with EN high.
  * No DRM card yet (DSI waits for the panel to attach).
* D2b: `modprobe` the reworked panel driver. Expect:
  * the "[drm] Initialized mediatek" card with `card*-DSI-1` connected, 1200x2000;
  * `fbcon` on the glass;
  * then the desktop with the existing compositor transform.
* Failure signatures:
  * "Enable iommu fail, ret -1" from mtk-smi-larb, or iommu translation faults: TF-A has no SMC 0x514. Use D2x and `cma=128M`.
  * Card missing with both mmsys bound: check `Not creating crtc` lines and the vdosys1 ovl-adaptor bind.
  * DCS -ETIME on the first `0xff` write: known; the retries are kept.
  * Black glass with backlight on: init or mode problem; compare with the variant-0 timings.
  * Backlight dark with a picture: LP8556 reg 0x16 (R5) or PWM pin.
  * SoC freeze at DRM init: vdosys1 hardware touched unpowered. Should be impossible after a clean D1; fallback is a kernel patch counting only available mmsys nodes (R2).

**D3: touch**
* Success:
  * `i2c_hid_of 0-0001` probes after the panel.
  * `hid-multitouch` binds `0018:0603:6E0C`.
  * `/proc/interrupts` GPIO6 counts only while touching.
  * evtest shows ABS_MT_SLOT and tracking ids.
* Failure signatures:
  * "unknown main item tag 0x0" (descriptor read during CTP boot): raise the delay.
  * 0 IRQs: init-order problem; use panel init in `enable` (§3b).
  * -EPROBE_DEFER forever: the panel was not registered (follower needs `of_drm_find_panel`).

**D4: GCE (optional).** Success: `mtk-cmdq-mailbox` bound and the DRM crtc using the mailbox. Revert on any hang or TEE complaint.

## 8. Risks

* **R1. LK.** The LK checker passes D1-D3 (§ results). The only DT-touching LK step D2 changes is the non-fatal "dsi panel index" write [I]. LK's own display (from its private `lk_main_dtb` + p10) is untouched by our DT, so the boot splash is unaffected.
* **R2. mmsys_dev_num.** If the vdosys1 route proves fragile, the upstreamable kernel fix is to count only `of_device_is_available()` mmsys nodes in `mtk_drm_get_all_drm_priv()`. That is a 5-line patch replacing `sunstone_drm_gate`.
* **R3. IOMMU SMC unknown on Amazon TF-A.** D2x is the proven fallback: no IOMMU, physical scanout. Larger CMA is needed: 3 x 9.6 MB buffers do not fit 32 MB.
* **R4. Domain power-on of VPPSYS1/VDOSYS1/ADSP_INFRA for the first time.** Errors are timeouts, not hangs, in scpsys. A hang would come from touching an unpowered block, which D1 does not do.
* **R5. LP8556 0x16.** lp855x writes ROM entries only in 0x98..0xaf (K/drivers/video/backlight/lp855x_bl.c:25-26), so the vendor's `0x16 = 0x0f` (LED string enable; the chip default is probably all strings) is not applied. It may only raise open-string faults. If the backlight misbehaves: a small lp855x patch, or keep `sunstone_bl_i2c` short term. EN must stay high (lcm_bl_en always-on), because lp855x configures only at probe (:474 and the probe path).
* **R6. Bias chip extra registers 0x02/0x03.** LK writes them every boot. With GPIO-only avdd/avee (D2) nothing rewrites them after a panel power cycle, and the chip resets them when ENP/ENN drop [I]. If the picture is wrong after the first blank/unblank, add a `ti,tps65132` node with outp/outn on GPIO130/129. Do **not** set min/max voltages: a read at registration would hit the NACK. Or keep the two writes in the panel driver.
* **R7. VRF18 always-on** in D2/D3. Safe; relax later.
* **R8. Probe order.** The panel module loads from the rootfs. mediatek-drm waits through component binding, not deferred-probe timeouts, but keep the panel module in the initramfs to avoid the old "DSI dead after deferred-probe timeout" class of failure.

## 9. Verified vs inferred (summary)

* **Verified:**
  * The dtsi/driver facts cited by line.
  * The config values.
  * D1/D2/D3/all compile without dtc warnings and pass `lk-dt-check.py`.
  * spm's provider list and the -ENOENT cause.
  * The mmsys_dev_num = 2 requirement and the dp_intf1 skip.
  * The lp855x ROM range.
  * The i2c-hid-of property names.
  * Vendor GPIOs, addresses and register values (vendor DTs and LK log).
* **Inferred, untested on hardware:**
  * Clean D1 probe and the domain power-ons.
  * IOMMU SMC support.
  * vdosys1 binding without DP.
  * LK's dsi-panel-index step staying non-fatal.
  * Bias/LP8556 behaviour without the vendor extra registers.
  * The touch follower ordering.
  * Touch working natively with mainline hid-multitouch.
  * 0037 being unnecessary.
