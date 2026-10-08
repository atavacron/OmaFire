# CHECKPOINT — 2026-09-21 — the faint row lines: **root cause found and fixed** (wrong vendor LCM variant)

**Resume here.** Supersedes `docs/CHECKPOINT-20260920-2223.md` for the *line artifact* work; that file
still holds the bring-up order, the guardrails and the p26/USB timeline. Every claim below is tagged
with how it was obtained (device read, on-glass observation by the user, or photo).

**HEADLINE (2026-09-21, later the same day):** the faint thin lines were the panel being driven with
the **wrong vendor LCD variant**. The Android driver picks between four NT36523 variants at runtime
(index 0 `nt36523n_tg_inx`, 1 `tg_inx`, 2 `nt36523n_kd_hsd`, 3 `kd_hsd`) using an ID read we cannot
perform; we had hardcoded index 1. Loading index 0 removed the lines **on the same reference pattern
that still showed them minutes earlier** — "gone on the grey too — the lines are really gone" (user,
on glass). Index 0 is now the driver default. See §5.

## 0. State at session end (device is UP, low-power state)

| item | value |
|---|---|
| kernel | `7.2.3-dirty #7`, `up ~1h` |
| console | `0525:a4a7` on **/dev/ttyACM1** (QinHeng `1a86:55d3` owns ttyACM0). `docs/lab/acm.py` needs `ACM_DEV=/dev/ttyACM1` |
| panel module | **`2026-09-21.3`, srcversion `021A579B847051618C79848`, sha `a4f6d6f5…`** staged at `/tmp/panel_pwr_v3.ko` (earlier builds `/tmp/panel_pwr_v2.ko`, `/tmp/panel_pwr_new.ko`, `/tmp/panel_pwr_nt36523b.ko` kept as rollback) |
| params | `drm=1 seq=1 variant=0 vdo_mode=1 dcs_tail=0 orientation=2` — `variant=0` is the built-in default now, so older load lines get the right panel automatically |
| scanout | `modetest -M mediatek -s 36:1200x2000` (fifo-held) → fb 64, XR24, painted with `drm_fbpitch.py` |
| not running | labwc/foot (killed for this work). Modules: `sunstone_drm_gate`, `sunstone_pwr_fix`, `sunstone_bl_pwm`, `sunstone_bl_brt`, `gpio_shared_proxy` |

Left deliberately as a **static modetest image** (cheapest state on host USB — see the brown-out rule).

## 1. THE BUG THAT IS FIXED — the vendor's msleep entries were replayed as DCS writes

`work-super/panel.dis` → `panel_init_dcs_cmd` (@0xa48) walks the vendor's init table as 24-byte
entries and branches on the **type field at +0**:

```
type 0 -> mipi_dsi_dcs_write(dsi, data[0], &data[1], len-1)
type 1 -> msleep(data[0])                     /* ldrb w0,[x8]; bl msleep */
```

`docs/lab/decode-vendor-lcm-init.py` documented the field as "not used by the walker" and decoded
**every** entry as a write. In `tg_inx_init_cmd` (340 entries: 338 writes + 2 delays + terminator) the
two type-1 entries became:

| vendor entry | meaning | what we did before |
|---|---|---|
| `[336]` type=1 datum `0x64` | **msleep(100)** after SLEEP OUT | sent DCS `0x64` with no parameters, no wait |
| `[338]` type=1 datum `0x05` | **msleep(5)** after DISPLAY ON | sent DCS `0x05` with no parameters, no wait |

So the panel was brought up with **zero settling time after sleep-out** (MIPI requires ≥ 5 ms) and was
sent two junk commands instead. `kd_hsd_init_cmd` has the identical pattern (entries 346/348).

**Fix (in tree, built, deployed, verified):**

* `docs/lab/decode-vendor-lcm-init.py` — reads the type field, emits `type` + `delay_ms`.
* `docs/lab/gen-panel-init-h.py` — folds type-1 entries into a new `<v>_delay[]` array (ms after each
  write, 0 = none) and keeps them **out** of the write blob.
* `docs/lab/lcm-json/{tg_inx,kd_hsd}.json` — decoded sequences kept in the tree (they used to live in `/tmp`).
* `panel_pwr_nt36523b.c` — `panel_send_init()` takes `delays[]` and `msleep()`s after the matching
  write; `DRV_VERSION 2026-09-21.1`.
* Result: `tg_inx` is now **337 writes (1024 bytes), 0 failed, 105 ms settle** (was 339 writes with the
  two phantom commands). Device-verified in dmesg on the new srcversion.
* Rebuild recipe unchanged: `make -C linux/build M=$PWD ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules`,
  then `NO_LOAD=1 bash docs/lab/deploy-module.sh /tmp/panel_pwr_new.ko` and `insmod` by hand with the
  params above (`deploy-module.sh` alone loads with defaults = wrong seq/vdo_mode).

**This did not remove the faint lines** (user, on glass, same reference pattern: "same as before").
It is still a real defect fixed: junk DCS commands gone, the panel now gets the vendor's own settling
times.

## 2. THE ARTIFACT, MEASURED (this is the new part)

The symptom is **faint thin lines over an otherwise correct picture**. Measurements, each from the user
looking at a purpose-built pattern on the glass:

| question | answer | instrument |
|---|---|---|
| visible on which grey levels? | every band, incl. black and light | `drm_fbgray.py` (4 grey bands) |
| which axis? | **across** the stripes = constant **row index** (fb y), i.e. row-tied; the fb is 1:1 with the panel here (no compositor transform) | `drm_fbruler.py` (12 numbered bands along fb x) |
| where along the frame? | spread over the whole length, roughly evenly | `drm_fbrows.py` (20 labelled 100-row stripes) |
| **pitch** | **2–4 rows** (matched the finest references) | `drm_fbpitch.py` (10 bands, reference grating 1 dark row per N, N = 2…100) |
| pitch after line rate +12% (`clock=188000`, 147 kHz, 67 Hz) | **unchanged (still 2–4)** | same instrument |

Row-tied + `2–4 rows` + invariant to the line rate is the signature of the panel's **own row driving**
(2-/4-line LC inversion visibility or an equally row-locked internal clock); a beat between the line
rate and an *independent* oscillator would have moved. Caveat that keeps one door open: an LED/oscillator
ripple **locked to the display clock** would also be pitch-invariant, which is the remaining candidate.

### Eliminated, each on the glass and not by argument

1. framebuffer/compositor content — `fb_axis.py` run-length through the terminal body: solid, both axes.
2. **burst vs non-burst** — reload with `vdo_mode=2`, `DSI_MODE_CTRL` read back as `1` (SYNC_PULSE):
   "same as before".
3. clock lane continuous — `vdo_mode=1` (`TXRX 0x3c`, `HSTX_CKLP_EN` clear): no change.
4. our post-init DCS tail — `dcs_tail=0` (it was writing COLMOD/2A/2B **into the vendor page** `ff 10/fb 01`,
   straight after the vendor's own `0x35`/`0x3b` pair in that page): "same as before". Left at 0.
5. the line rate — ±12% (`clock=188000`): pitch unchanged.
6. the panel's settling delays — fixed in §1: artifact unchanged.
7. earlier sessions, not re-run: porches (shadowed in burst), PHY lane drive, bias-chip values, pixel
   format (only regrouped the *content* bands), MADCTL (no-op in video mode).

## 3. Host register state (objective, read-only) — all as mtk_dsi intends

`docs/lab/dsi_regs.py` (new) dumps the live DSI host regs: `MODE_CTRL 0x14 = 3 (BURST)`,
`TXRX 0x18 = 0x3c` (LANE_NUM 0xF, no `HSTX_CKLP_EN`, EOT enabled), `PSCTRL = 0x00030e10`
(PS_WC 3600, PS_SEL 3 = RGB888 packed), line bytes `HSA 20 + HBP 98 + 3600 + HFP 102 = 3820`
(= htotal 1276 × 3 − 8 overhead, matching `mtk_dsi_config_vdo_timing_per_frame_lp`; mt8188 takes that
path because its driver_data sets `support_per_frame_lp`), `HSTX_CKL_WC 317`, PHY timing
`lpx 8 / prep 10 / zero 13 / trail 11` (mainline's formula at 1010.6 Mbps/lane), `vsa 1 / vbp 173 / vfp 26`,
`size_con 1200×2000`. `DSI_CON_CTRL = 0x01000000` (bit 24, `DSI_EN` clear) and `DSI_INTSTA = 0x80000790`
are the two readings mainline does not define; they read the same in every mode, so they are not being
chased.

## 4. New lab tools (all in tree, pushed to `/tmp` on the device)

| file | what |
|---|---|
| `docs/lab/drm_fbgray.py` | 4 grey bands + corner markers — "which grey levels show it" |
| `docs/lab/drm_fbruler.py` | 12 numbered 100px bands along fb x — "which axis" |
| `docs/lab/drm_fbrows.py` | 20 numbered 100-row stripes — "where along the frame" |
| `docs/lab/drm_fbpitch.py` | 10 bands, reference grating 1 dark row per N (2…100) — **the pitch, by matching** |
| `docs/lab/dsi_regs.py` | live DSI host register dump with an interpretation block |

Pattern (that worked): a *reference to match against* beats asking for a measurement. "Which band has the
same spacing as the faint lines" got an answer in one round; "how far apart are they" got none.

## 5. ROOT CAUSE — we were replaying the wrong one of the vendor's four LCD variants

### How the Android driver decides (the thing we could not see from the Linux side)

`work-super/panel.dis` → `lcm_power_manager` (@0x36c) does not hardcode an LCD init sequence. It
switches on a **one-byte `.data` variable the symbol table names `vendor_id`** (`ldrsb` at 0x788),
indexes a pointer table at `.rodata+0x8fa0`, and hands the result to `panel_init_dcs_cmd`. The array's
relocations map:

| index | init table | vendor's own log string |
|---|---|---|
| 0 | `.rodata+0x2b00` `nt36523n_tg_inx_init_cmd` (341 writes) | "nt36523n tg inx panel,vendor_id = %d loading." |
| 1 | `.rodata+0x4b40` `tg_inx_init_cmd` (337) | "nt36523b tg inx panel,vendor_id = %d loading." |
| 2–5 | `.rodata+0x0888` `nt36523n_kd_hsd_init_cmd` (363) | "nt36523n kd hsd panel,vendor_id = %d loading." |
| 6 | `.rodata+0x6b20` `kd_hsd_init_cmd` (347) | "nt36523b kd hsd panel,vendor_id = %d loading." |

`vendor_id` starts at `0xff` (-1) and is filled at runtime by **`get_lcm_id`** (`rodata+0x00e7`,
"3get lcm_id failed.", "[nt36523] %s, vendor id = 0x%x"), i.e. a **DCS read of the panel's ID**. The
mask `tbnz w9,#0` on `0x63` keeps indices {0,1,5,6}; anything else prints "Not match correct ID, loading
default init code..." and falls back to `nt36523n_kd_hsd`. `panel_get_modes` does the same switch for the
**mode struct** (`.rodata+0x8f28` = `nt36523n_tg_inx_mode`, `0x8eb0` = `tg_inx_mode`).

Mainline DCS **reads never answer on this unit**, so the ID check cannot be reproduced here — the
variant has to be chosen. We had been replaying index **1** (`tg_inx`, the NT36523B table).

### Why index 0 is the right one here

- the panel glass is INX (established 2026-09-19), so the `kd_hsd` pair is out;
- this unit's **touch controller is NT36523N** (the vendor's own touch module is `i2c-hid-nt36523n.ko`),
  which is what the two `nt36523n_*` variants are named for;
- and, decisively, **loading index 0 removed the lines on the glass**.

### What differs between the two tables (host-decoded, `docs/lab/diff-lcm-variants.py`)

* lengths 337 vs 341 writes (one entry inserted at 14); alignment-aware diff: **258 entries common,
  37 edit blocks** — so the difference is real register values, not a shift. Samples:
  `0x05: d9→d1`, `0x0d: 23→63`, `0x91: 0x44→0x40`, `0x92: 0x4c→0xb7`, `0x94: 0x86→0xaa`,
  `0x1b: 00→22`, `0x3a/0x3b: 0x3c/0x32→0x70/0x5d`, `0x4a/0x4b: 0x3c/0x32→0x70/0x5d`.
* mode: `tg_inx` clock 168432 kHz / htotal 1276 / vsync 2026–2027 / vtotal 2200 vs
  `nt36523n_tg_inx` **clock 167112 / htotal 1266 / vsync 2030–2031 / vtotal 2200**.
* params struct `pll_clk`: `ext_tg_inx_params` = **538**, `ext_nt36523n_tg_inx_params` = **533**
  (the other two = 533), i.e. the vendor's own per-variant link clock differs too.
* both variants carry the same two vendor `msleep` entries (100 ms after `0x11`, 5 ms after `0x29`).

### The change (in tree, built, deployed, defaulted)

* `panel_init_data.h` now carries **all four** variants (`_blob/_len/_delay` + `_N`), regenerated with
  `gen-panel-init-h.py`; `docs/lab/lcm-json/` holds the decoded JSON for all four.
* `docs/lab/diff-lcm-variants.py` (new) — the alignment-aware comparison above, re-runnable.
* `panel_pwr_nt36523b.c` — `variant=` module param (0..3; `-1` = follow `seq`), an
  `nt36523n_tg_inx_mode` struct, and `lcm_pick()/lcm_blob()/lcm_len()/lcm_delay()/lcm_n()/lcm_mode()`
  routing both the init table **and** the mode. **Default `variant = 0`**; `DRV_VERSION 2026-09-21.3`.
* Evidence, device-side, on the *default* load line (`drm=1 seq=1 vdo_mode=1 dcs_tail=0 orientation=2`,
  no `variant=` given):
  `prepare: drm, seq=tg_inx variant=nt36523n_tg_inx(0)` →
  `init nt36523n_tg_inx: 341 writes (1040 bytes), 0 failed, 105 ms settle`.
* Glass: the same 10-band reference pattern that read "same as before" under `tg_inx` now reads
  **gone** (user, on glass).

## 5b. What is left

1. **Narrow it: table or mode?** Index 0 changes both. Cheapest cut: load `variant=0 clock=168432`
   (new table, old clock) — if the picture stays clean the clock is not what mattered; if the lines
   return, the fix is the *mode*, not the register table. Needs one reload + one look at the glass.
2. **Causal A/B (optional, for the record):** load `variant=1` again and confirm the lines come back.
   The change of state above is already strong, but this is the clean falsification test.
3. **Make the picture path boot-safe.** Still the open blocker for `drm=1` at boot (stale `drm_panel`
   survives an unload and `of_drm_find_panel()` walks it → oops; a boot with the drm build never
   reached a console). The boot config stays `drm=0` until that is fixed; the picture is manual.
4. **Superseded / no longer needed:** the LED-ripple and `mtk_panel_params` theories in the earlier
   draft of this section — the artifact is explained by the variant, and both are cheaper to revisit
   only if (1) shows the register table is irrelevant.

## 6. Guardrails (unchanged) + new

* Never `reboot`/`poweroff` from the shell; never `rmmod` the panel with a DRM client outstanding.
* Do not leave a pixman desktop unattended on host USB (brown-out). Prefer a static modetest image.
* `ACM_DEV=/dev/ttyACM1` this boot; `acm.py` defaults to ttyACM0 (QinHeng) and silently gets nothing.
* `deploy-module.sh` loads with module defaults — for this panel always `NO_LOAD=1` and `insmod` by hand.
* When a vendor table is decoded, **check the entry type field** — a dropped `msleep` is invisible in
  every "N writes, 0 failed" log line.

## 7. "Is our kernel whole?" — measured inventory (2026-09-21, at the fix)

Method: what the *running* kernel actually exposes vs. what the vendor ships (194 `.ko` in
`work-super/mods/`) and what our own DTB declares (decompiled
`linux/build/arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dtb`, 3898 lines → `/tmp/ours.dts`).

Running-kernel absences, read over the console: `/sys/class/power_supply` **empty**, `/sys/class/thermal`
**empty** (while `/proc/device-tree/thermal-zones` exists), `/proc/asound/cards` **empty**,
`/sys/class/net` = **lo only**, `/sys/bus/iio/devices` empty, no `/sys/class/backlight`, `/sys/class/drm`
= card0 + card0-DSI-1 only (no `renderD*`), `/dev/input` = 3 events (touch works), ~20 i2c devices
present but mostly unbound. Working: display (DSI/panel/backlight via our modules), touch, UFS/eMMC,
USB gadget console, regulators/pinctrl/clocks/IOMMU/SMI/CMDQ.

| subsystem | ours | vendor | why it is absent here | rough cost |
|---|---|---|---|---|
| **thermal** | DT ✓ (`thermal-zones`, `mediatek,mt8188-lvts-ap` + `-mcu`); `MTK_LVTS_THERMAL=m`, `MTK_THERMAL=m` | soc_temp_lvts, mtk_cm_mgr(+mt8188), lvts_thermal, thermal-generic-adc, virtual_sensor_* (Amazon governor), backlight_cooling | **module not deployed** — `/lib/modules/7.2.3-dirty` has no `kernel/drivers/thermal/mediatek/`; nothing to autoload | **cheap** (deploy + `modprobe`) |
| **GPU** | DT ✓ `gpu@13000000` `status=okay`, `compatible = "mediatek,mt8188-mali", "arm,mali-valhall-jm"`, OPP + 3 power-domains + speed-bin; `DRM_PANFROST=y` | mali_kbase + mtk_gpufreq/mtk_gpu_hal/mtk_gpu_qos, `mediatek,mali_dvfs_hint` | panfrost never bound → no render node; read dmesg for the probe error first | **cheap to diagnose**, medium to fix |
| **battery / charging / PD** | nothing: no DT node at all (`charger`/`battery`/`fuel`/`tcpci` = 0 hits) | `mediatek,mt6359p-gauge`, `mediatek,charger` + `,pe`/`,pe2`/`,pe4`/`,pd`, rt9467-charger, mtk_charger_framework/algorithm/chg_type_det, fusb251/husb311/rt1711h TCPC, max20342, switch_class/tcpc_class | no mainline MTK charger equivalent; PE/PD fast-charge stack is proprietary | **large**; the *gauge* half is coverable (`MEDIATEK_MT6359_AUXADC=m` is already on) |
| **audio** | DT has sound/mt6359/afe nodes | snd-soc-mt8188-afe, snd-soc-mt6359(+p-accdet-sunstone), snd-soc-amic, dbmdx-codec | `SND_SOC_MT8188` and `SND_SOC_MT6359` are **not in our .config at all** | medium (config + machine driver + amp) |
| **WiFi / BT** | only a `memory-wifi` reserved-memory node | wlan_mt7902_sdio(+prealloc/reset), btmtk_sdio_unify, conninfra-adjacent glue | no wifi device node; `MT76*` and `BT_MTKSDIO` not enabled | large (+ firmware/calibration from the vendor partition) |
| **sensors** | `sensor`/`hall` strings only, no accel node | sensor_list/sensor_probe, stk8xxx, ltr578, bu520, mpl3115 | DT + drivers | medium |
| **camera / VPU / JPEG** | none (`MTK_CAMERA`, `MTK_VPU`, `MTK_JPEG` absent) | mtk-cam-isp, mtk-cam-plat(-util), mtk_ccu, mtk_isp_vmm, imgsensor, mtk-vcodec-dec/enc-v2, mtk_vcu | entirely proprietary MTK stacks | **out of scope** for now |

Platform glue that is *present and fine* (worth not re-litigating): MTK_IOMMU, MTK_SMI, MTK_CMDQ,
MTK_PMIC_WRAP, MTK_SCPSYS, MTK_MMSYS, MTK_SVS, MTK_DEVAPC, MEDIATEK_WATCHDOG, MMC_MTK,
REGULATOR_MT6359/MT6360/MT6315, CHARGER_MT6360 + TYPEC_MT6360 (built, but no DT node), MTK_DP/HDMI
deliberately off (no DP/HDMI on this SKU).

Suggested order, safety first: **thermal → GPU (diagnose) → battery/gauge → audio → wifi → sensors**.
Rationale: thermal is nearly free and is what keeps every later experiment from cooking the SoC; the GPU
node is already declared and panfrost already matches it.

## 8. The thermal step, executed — and what it actually found (2026-09-21, later)

**The kernel boots the OEM device tree, not ours.** Evidence: `/proc/device-tree/model` = `MT8188JV/A`
(ours says "Amazon Fire Max 11 (sunstone)"), the LVTS node is `/lvts@1100b000` with the vendor
compatible `mediatek,mt8188-lvts` (ours: `thermal-sensor@1100b000` / `mediatek,mt8188-lvts-ap`), and
cmdline carries `androidboot.dtb_idx=0 androidboot.dtbo_idx=3`. **None of our boot images contain a DTB
at all** (grepped `boot-ourkern-stockrd.img`, `boot-stockkern.img`, `boot.img`, `boot-amazon510-*` for
both model strings and both node names: zero hits), so the bootloader supplies it — our
`mt8188-amazon-sunstone.dtb` never reaches the kernel, which is why every DT-dependent subsystem the
mainline drivers expect is silent rather than merely unconfigured.

Consequences measured this session:
* `lvts_thermal.ko` loads and **binds to nothing**: modalias
  `of:NlvtsT(null)Cmediatek,mt8188-lvts` has no match in `lvts_of_match[]`. `/sys/class/thermal` empty.
* A runtime overlay would be the clean no-flash fix, but **the configfs front-end is not built**:
  `mkdir /sys/kernel/config/device-tree` → `Operation not permitted` (we have `CONFIG_OF_OVERLAY=y`,
  the configfs bridge is a separate symbol and is off). Overlay kept at
  `linux/sunstone-overlays/lvts-compatible.dts` (+`.dtbo`) with that status recorded in its header.
* So the vendor compatible was added **driver-side** in `linux/upstream/drivers/thermal/mediatek/lvts_thermal.c`
  (`{ .compatible = "mediatek,mt8188-lvts", .data = &mt8188_lvts_ap_data }`), built as an external module
  and installed over `/lib/modules/7.2.3-dirty/kernel/drivers/thermal/mediatek/lvts_thermal.ko`
  (original kept as `.orig`). Nothing else about the vendor node blocks mainline, checked in source:
  unnamed `devm_clk_get_enabled(dev, NULL)` (so `clock-names = "lvts_clk"` is fine), the calibration
  reader walks `nvmem-cell-names` itself (so the vendor's single `e_data1` cell is fine), resource 0
  and IRQ 0 are what it uses. **Build note:** `make -C linux/build …` cannot be re-entered (its generated
  Makefile sets KBUILD_OUTPUT to itself) and `make O=… -C linux/upstream` refuses because the source tree
  also holds a Sep-10 in-tree build. What works: `make -C linux/build M=<abs dir> … modules` (external).
* **Unresolved at handoff:** the patched module is installed and loads, the device
  `/sys/bus/platform/devices/1100b000.lvts` still shows no `driver` link, and no lvts line appears in
  dmesg. Next diagnostic (was in flight when interrupted): `cat /sys/bus/platform/devices/1100b000.lvts/uevent`
  and `ls -l …/of_node` — a platform device with a **NULL `of_node`** would explain a silent no-match even
  with the alias present; `driver_override` is the other candidate.

### Bonus finding: a kernel thread is burning a whole core

`ps -eo pcpu,stat,comm` on the device shows `[sunstone-wdt]` (pid 126, ppid 2 = kthreadd) at **~99% CPU**,
continuous since boot — this is the load average 1.0 observed all session, and on a tablet on a slow USB
charge it is pure heat and battery. It comes from `linux/upstream/drivers/firmware/sunstone-led.c`: a
bring-up hack that pets the MTK TOPRGU watchdog so it cannot reset the board while the real wdt driver is
absent, implemented as `for (;;) { sunstone_wdt_pet(); cpu_relax(); }` bound to CPU1 — **no sleep**.
It is built-in (`late_initcall`), so it cannot be unloaded; the fix is code plus a kernel rebuild and a
p20 reflash (the same flash the DT question needs). The file already contains `sunstone_wdt_disarm()`
(clears `WDT_MODE_EN` on TOPRGU), which is only called from the module exit path.

### Power state as left (screen dark, on purpose)

`modetest` killed → `disable: display off` → `unprepare: sleep in` → `panel powered down`; the panel module
was then reloaded `drm=0 pwr=0 pw_leden=0` so `leden` (gpio-144 via the shared-GPIO proxy, visible as
`leden … out lo` in debugfs) is deasserted and the LED string is off. Touch untouched (`/dev/input/event0-2`
still present). To restore the picture: `insmod /tmp/panel_pwr_v3.ko drm=1 seq=1 variant=0 vdo_mode=1
dcs_tail=0 orientation=2` then the fifo-held `modetest -s 36:1200x2000`.

## 9. Getting the *desktop* up — what stands between here and there (2026-09-21, surveyed)

Facts established by reading the device, not assumed:

* **`sunstone_drm_gate` must be loaded *before* the panel module attaches or there is no card** — the
  project's own `sunstone-kiosk.service` header says it outright (`modprobe sunstone_drm_gate`, "mmsys_dev_num
  2 -> 1, else no card"). Consistent with what was observed: with the panel at `drm=0` there is **no
  `/dev/dri` at all**; the card comes up when the panel module attaches. Any desktop work must load the gate
  first, then the panel, then the compositor.
* **The compositor tooling is already installed**: `labwc`, `cage`, `foot`, `sddm`; `/usr/share/wayland-sessions/`
  has `labwc.desktop` (plus phosh, hyprland, gnome). No `wlr-randr`, no `sway`/`weston`.
* **sddm is enabled but dead**: `Active: failed (Result: start-limit-hit)`, `status=127` — the exec failed
  (missing shared library), and **there is no network on this device** (no wifi driver), so a missing
  package cannot be installed. Practical consequence: the desktop must be started **without** a display
  manager — directly (`labwc` as the session), reusing the late/bounded/reversible shape of the existing
  kiosk unit rather than fighting sddm.
* **No GPU render node** (`/dev/dri` has no `renderD*` when the card is up), so the compositor must run on
  **pixman**: `WLR_RENDERER=pixman labwc`. GL-only compositors (Hyprland, GNOME) are out until the GPU works.
* `sunstone-kiosk.service` (disabled) is the template: late, timeout-bounded, after multi-user, reversible
  (`systemctl disable --now` + delete), and it exists precisely so the panel has a DRM master holding a
  modeset — modetest today, a compositor next.

So the desktop path is a *sequence*, not a port:

1. `modprobe sunstone_drm_gate`
2. `rmmod panel_pwr_nt36523b; insmod …panel_pwr_nt36523b.ko drm=1 seq=1 variant=0 vdo_mode=1 dcs_tail=0 orientation=2`
   (variant 0 = the fix; `orientation=2` is what the compositor reads to rotate the panel output)
3. `WLR_RENDERER=pixman labwc` (with `foot` as the terminal), instead of the held `modetest`
4. then make it survive reboot: boot config `drm=1` and a desktop unit cloned from `sunstone-kiosk.service`
   (sddm stays out of the way), with the gate in `ExecStartPre` ahead of the panel module.

Two things to weigh before running it: the screen being lit is the drain you just moved away from, and the
`sunstone-wdt` core peg (§8) is still there burning heat; and the *quality* items (GPU, thermal, battery
reporting, wifi) all wait on the same DT round that needs a kernel rebuild + p20 reflash.

### Verified sequence (2026-09-21, executed — desktop on glass)

Gate and panel, screen still dark (`pw_leden=0` keeps the LED string off while the card comes up):

```
modprobe sunstone_drm_gate
rmmod panel_pwr_nt36523b
insmod /tmp/panel_pwr_v3.ko drm=1 seq=1 variant=0 vdo_mode=1 dcs_tail=0 orientation=2 pw_leden=0
#   -> /dev/dri/card0 (no renderD), connector 36 DSI-1 connected, "panel orientation 2 -> 0",
#      init nt36523n_tg_inx: 341 writes (1000+40 B), 0 failed, 105 ms settle, leden logical=0
```

Compositor — **`seatd` is the missing piece**, not labwc: this shell's logind session has `SEAT="-"`, so
libseat's logind path cannot take DRM control and this libseat has **no `builtin` backend**
(`No backend matched name 'builtin'` → `Unable to create seat`). `docs/lab/labwc-try.sh` is the recipe and
it works as-is (it starts seatd itself, waits for `/run/seatd.sock`, then `nohup labwc -s foot`):

```
sh /tmp/labwc-try.sh        # XDG_RUNTIME_DIR=/tmp/xdg LIBSEAT_BACKEND=seatd WLR_RENDERER=pixman \
                            # WLR_BACKENDS=drm,libinput WLR_NO_HARDWARE_CURSORS=1 WLR_LIBINPUT_NO_DEVICES=1
#   -> labwc -s foot + foot running, holding /dev/dri/card0 (F...m), wayland-0 socket in /tmp/xdg
#   -> only benign output: no user dbus ("Failed to connect to user scope bus"), locale 'C' -> C.UTF-8
```

**Rotation: the kernel reports it, wlroots ignores it.** Connector 36 carries `panel orientation` = **2
(Left Side Up)** (property 37, immutable enum) yet wlroots left the output at `Transform: normal` and the
glass came up sideways. Fix is the one the 09-20 session used, and `/tmp/wlr-randr` is still on the device
(it is not installed in /usr/bin):

```
XDG_RUNTIME_DIR=/tmp/xdg WAYLAND_DISPLAY=wayland-0 /tmp/wlr-randr --output DSI-1 --transform 90
#   -> "Transform: 90" confirmed by /tmp/wlr-randr; grim screenshot of the output captured (15 KB, /tmp/shot.png)
```

So a lit desktop = gate → panel `drm=1 … pw_leden=1` (LEDs on) → `sh /tmp/labwc-try.sh` → `wlr-randr
--transform 90`. Note the ordering hazard from 09-18 is real and was respected: **kill labwc/foot *and*
seatd before `rmmod panel_pwr_nt36523b`** (a reload re-enumerates the card and a stale seatd gives
`Broken pipe` on bind); `labwc-try.sh` restarts seatd only if it is *not* running, so kill it explicitly.

**Open at handoff:** the tablet's USB gadget dropped off the host during this work (host now enumerates
only the QinHeng `1a86:55d3`; `/dev/ttyACM1` gone) — the desktop was already up and rotated at that point,
so nothing is lost on the device, but the console needs a replug (or power-cycle) before any further
device work. Whether wlroots' missing panel-orientation handling is a labwc/wlroots version gap or a
property-order issue on our side is uninvestigated; the `wlr-randr` step covers it either way.
