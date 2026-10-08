# CHECKPOINT — 2026-09-22 ~06:15 local — thermal SOLVED (14 zones); GPU shim built; tablet OFF (battery)

> **RESUME HERE.** State + procedure below; §1 is what hardware proved. This supersedes
> `docs/CHECKPOINT-20260921-desktop-resume.md` (its resume order is now historical — everything in it
> was executed and extended here).

## 0. State in one line

Thermal is **fixed end-to-end on hardware** — 14 of 15 OEM zones live and sane (37–49 °C, little cores
hottest = the `sunstone-wdt` pegged core) via two new external modules (`mtk_devinfo_nvmem` supplier +
vendor-derived sunstone LVTS table); the GPU panfrost shim is **built and verified** (`aad08fc9…`) with
its deploy sequence staged below; then the **tablet battery died** (it was *running* on host USB — net
negative with the wdt core + screen). It is now **OFF, charging**. Host rebooted once (power outage
05:05) and all artifacts survived sha-verified. **p26 needs a full e2fsck (TWRP) — now evidence-backed
and due** (109-error counter; `e2fsck -fn` finds 3 bookkeeping mismatches, no data loss).

## 1. Proven on hardware today

| Claim | Check |
|---|---|
| Resume-from-off complete: panel fix persistent | `install-panel-pwr.sh` → module `a4f6d6f5…` in `extra/`, depmod ok, unit enabled, `drm=0` conf |
| Desktop restored | labwc+foot on `card0`, `wlr-randr` reports `Transform: 90`, DSI-1 1200×2000@60 |
| DCS init runs at **first modeset**, not at insmod | `init nt36523n_tg_inx: 341 writes, 0 failed, 105 ms settle` appeared at labwc's first commit (correction to the 09-21 resume doc's expectation) |
| LVTS defer chain root-caused | `devices_deferred`: `1100b000.lvts … wait for supplier /efuse@11f20000/data1`; supplier `mediatek,devinfo` has **no driver** (0 tree hits) |
| devinfo nvmem supplier works | `mtk_devinfo_nvmem` bound → `nvmem0` (0x11f20000/0x1000) → `lvts-clear` in deferred → LVTS bound |
| Zone-id ↔ sensor map (vendor) decoded from `soc_temp_lvts.ko` | `mt8188_tc_settings` + device `thermal-sensors` ids agree; table in §2 |
| Sunstone LVTS table correct | `SWAP_RC:0` → **14 zones 37–49 °C**, spread matches known heat source; no raw=0 garbage (was 275460 = `golden_temp_offset` exactly) |
| GPU node diagnosis | silent non-match: node compats `mediatek,mali`,`arm,mali-valhall` are in **neither** builtin table nor deferral; force-bind impossible (`probe` requires `of_device_get_match_data`) |
| Power outage survival | tablet rode through on battery (up 2:35 continuous across the host reboot); modules/zones/desktop/card0 all carried |

## 2. Thermal — how it got fixed (the chain)

1. **Supplier**: `11f20000.efuse` (`mediatek,devinfo`, 4 KiB, cells as DT children — `data1` = 64 B @
   0x1bc) had no driver → every consumer (LVTS calibration) deferred silently. New external module
   `linux/sunstone-mods/mtk_devinfo_nvmem/` (mtk-efuse.c pattern: readb loop, `add_legacy_fixed_of_cells`)
   registers an nvmem provider. Installed in `extra/` + depmod → OF alias autoloads it at boot.
2. **Mapping**: the vendor driver (`soc_temp_lvts.ko`, MTK, from the vendor_boot ramdisk) registers zones
   with a **flat id 0..14**. OEM DT ids: `soc_max=0, cpu_little1-4=1-4, cpu_big0/1=5-6, apu=7,
   gpu1/2=8-9, soc1-3=10-12, cam1/2=13-14`. Its `mt8188_tc_settings` (6 × 64 B) maps:
   - MCU domain = **second reg window** (`reg[1]` @0x11278000): TC0 @0x000 ids 0-3, TC1 @0x100 ids 4-5
   - AP domain = first window (@0x1100b000): TC2 @0x000 id 6 on **sensing point 1**, TC3 @0x100 ids 7-9,
     TC4 @0x200 ids 10-11, TC5 @0x300 ids 12-13
   - id 14 (cam2) = vendor "dominated sensor" special case — deliberately unmapped (zone stays unbound)
3. **Math was already identical** to mainline mt7988 ops (`temp = golden*500 + 250460 + (−250460*raw>>14)`,
   golden default 50 — vendor's own gt@bit16 also yields 0/"fake" on this unit). Efuse calibration
   (the ≈35000 u24 `g_count` values) feeds EDATA only — not the temperature.
4. **Patch** in `linux/upstream/drivers/thermal/mediatek/lvts_thermal.c`: `domain` field on
   `lvts_ctrl_data`, optional `base2` window (`devm_platform_get_and_ioremap_resource(pdev, 1)`), ctrl
   base selected by domain, `mt8188_lvts_sunstone_ctrl[]/…_data` with `dt_id` = vendor ids 0-13 and
   `cal_offsets` at the e_data1 stream positions, and the match table: `mediatek,mt8188-lvts` → sunstone
   data (the `-ap`/`-mcu` names keep the mainline tables for mainline DTs).
5. Live result (post-swap): `soc_max 47.3, little 46–49, big 38–47, gpu/apu/soc/cam 37–41 °C`.

## 3. GPU — diagnosis and the ready shim

- OEM node `13000000.mali`: compats `mediatek,mali` + `arm,mali-valhall` (mainline table has
  `arm,mali-valhall-jm` and `mediatek,mt8188-mali`, **not** these), regulator **`ged-supply`** (not
  `mali`), **no `power-domains`**, `reg 0x13000000/0x40000`, IRQs 0x17d/0x17e, OPP-v2. Silent
  non-match: no dmesg, not in `devices_deferred`.
- `driver_override` force-bind cannot work: `panfrost_probe` does
  `comp = of_device_get_match_data(); if (!comp) return -ENODEV;` (verified: BIND_RC=1).
- **Shim** `linux/sunstone-mods/panfrost_sunstone/` (whole driver copied): `dt_match` gains
  `mediatek,mali` + `arm,mali-valhall` → `mt8188_sunstone_data` (`ged` supply, `num_pm_domains = 0`,
  `GPU_QUIRK_FORCE_AARCH64_PGTABLE`); platform driver renamed **`panfrost-sunstone`** (builtin registers
  `panfrost` → `driver_register` would EEXIST); tree-custom hooks neutralized: `sunstone_kmsg_dump_now()`
  stubbed (vmlinux symbol, unexported) and `panfrost_pm_ops` un-exported (`EXPORT_GPL_DEV_PM_OPS` exists
  for `sunstone_mali_fix` → "exported twice" modpost error).
- Built + ad-hoc verified 10/10 (`/tmp/hermes-verify-panfrost.sh`): **`panfrost_sunstone.ko`, 138160 B,
  sha `aad08fc98a513d98…`**, vermagic `7.2.3-dirty … aarch64`. NOT yet loaded anywhere.

## 4. Artifacts (host, sha-verified)

| Path | What | Identity |
|---|---|---|
| `linux/sunstone-mods/mtk_devinfo_nvmem/mtk_devinfo_nvmem.ko` | nvmem supplier for `mediatek,devinfo` | `d335915a…` |
| `linux/upstream/drivers/thermal/mediatek/lvts_thermal.ko` | sunstone LVTS (dual-window + vendor ids) | `8a032f4c…` |
| `…/lvts_thermal.ko.presunstone` | rollback build (mt8188-lvts→ap_data era) | `268338ea…` |
| `linux/sunstone-mods/panfrost_sunstone/panfrost_sunstone.ko` | GPU shim, ready to deploy | `aad08fc9…` |
| `docs/lab/lp-extract.py` | read-only liblp reader (super.img → partitions) | new tool |
| `docs/lab/undo-kit/vendor.img` | vendor partition (510 MB, via lp-extract) | extraction |
| `docs/lab/work/vendorboot-ramdisk/` | vendor module corpus (19 MB, gzip@4096 VNDRBOOT v3) | contains `soc_temp_lvts.ko` |
| `/tmp/hermes-verify-{devinfo,panfrost}.sh` | ad-hoc verify scripts (10/10, 8/8-class checks) | attestation |

Device-side (persistent on p26): `extra/panel_pwr_nt36523b.ko` (`a4f6d6f5…`), `extra/mtk_devinfo_nvmem.ko`,
`kernel/drivers/thermal/mediatek/lvts_thermal.ko` (sunstone) + `.orig`, `panel-pwr-rebind.service` enabled,
`/etc/modprobe.d/panel_pwr.conf` (`drm=0`).

## 5. Resume sequence (tablet is charging; let it charge OFF first)

Host USB cannot run the tablet net-positive (wdt core + screen drain faster than the port charges) —
charge powered-off, then:

```
# 1. console (tablet = 0525:a4a7 → ttyACM1 while the QinHeng dongle owns ttyACM0;
#    acm.py/push-file DO NOT auto-detect — export ACM_DEV first (silent misroute otherwise))
bash docs/lab/wait-shell.sh            # auto-detects and validates the shell

# 2. GPU shim deploy (the one open experiment)
export ACM_DEV=$(…)                    # or /dev/ttyACM1
NO_LOAD=1 REMOTE=/tmp bash docs/lab/deploy-module.sh linux/sunstone-mods/panfrost_sunstone/panfrost_sunstone.ko
python3 docs/lab/acm.py send 'install -m 0644 /tmp/panfrost_sunstone.ko /lib/modules/7.2.3-dirty/extra/ && (cd /lib/modules/7.2.3-dirty && depmod -a) && echo "" > /sys/bus/platform/devices/13000000.mali/driver_override && modprobe panfrost_sunstone; echo RC:$?; sleep 2; ls -l /sys/bus/platform/devices/13000000.mali/driver; dmesg | grep -iE "panfrost|mali" | tail -12; ls /dev/dri/'
# expect: driver link …/panfrost-sunstone, dmesg panfrost GPU-ID probe lines, /dev/dri/renderD128
```

**Fallbacks, in order:** (a) probe error → read dmesg (next likely gate: `ged-supply` regulator provider
not ready → `devices_deferred` will say so, same playbook as LVTS); (b) wrong-IRQ/quirk noise → try
`.data` = `mediatek_mt8188_data`-equivalent fields in the shim (3 named pm-domains will not attach —
harmless); (c) anything worse → `rmmod panfrost_sunstone` and the GPU returns to status quo. No flash is
involved at any step.

Also free with this boot (persistence live-fire test): `mtk_devinfo_nvmem` and `panel-pwr-rebind` autoload
paths get exercised. udev did **not** autoload `lvts_thermal` at earlier boots despite its alias — if
thermal is missing after boot, `modprobe lvts_thermal` and investigate udev later (or add a unit).

## 6. Open items, in the order worth doing

1. **GPU shim deploy + test** (above) — the gate to GLES → Hyprland → real Omarchy.
2. **p26 e2fsck via TWRP** (`docs/lab/twrp-fsck-p26.sh`) — evidence-backed and due: `error count since
   last fsck: 109`, `e2fsck -fn` shows group #373 dir count (469→461) and free-inodes off-by-1. Bookkeeping
   drift from unclean power-downs; repair needs the fs unmounted (TWRP). p20 untouched, reversible.
3. **Desktop persistence** — boot config `drm=1` + a desktop unit cloned from `sunstone-kiosk.service`
   (late, timeout-bounded; `wlr-randr --transform 90` in autostart). Keep `drm=0` until deliberate.
4. **p20 DT round** (one rebuild + reflash): `sunstone-wdt` sleep/disarm (recovers a core + the heat +
   the battery math), `OF_CONFIGFS` (runtime overlays), optionally our own DTB — the standing road to
   battery/audio/wifi/sensors.
5. cam2/id14 "dominated sensor" (cosmetic).
6. Wi-Fi/audio/battery remain vendor-locked behind the OEM tree (deferred map captured in
   `docs/CHECKPOINT-20260921-lines.md` §8 + today's `devices_deferred`).

## 7. Hard-won corrections (read before touching the console or building)

1. **`export ACM_DEV` first.** `acm.py`/`push-file.sh` default to `/dev/ttyACM0` = the QinHeng dongle;
   misroute is silent and wastes whole transfers. `wait-shell.sh` auto-detects; nothing else does.
2. On-device `hexdump`: **`-e` inside `$()` prints empty** — use `-C`, or run `-e` standalone.
3. DCS init (341 writes) fires at **first modeset/panel-prepare**, not at insmod — don't chase it early.
4. Verification scripts: `set -o pipefail` + `grep -q` on a producer pipe = **SIGPIPE false-FAILs** (grep
   exits on first match, producer dies). Capture to a var first. Bit twice in one session.
5. This tree's panfrost exports `panfrost_pm_ops` via `EXPORT_GPL_DEV_PM_OPS` (for `sunstone_mali_fix`) —
   a copied driver re-exporting it fails modpost ("exported twice"); and `panfrost_device.c` calls
   unexported `sunstone_kmsg_dump_now()` — stub it in copies.
6. `flip_done timed out` ×3 at a rotation modeset is tolerable (one-shot trio, `wait_for_vblanks`
   warnings at the two modesets); the screen is not frozen.
7. Running the tablet on host USB is net-negative (battery died mid-session while plugged in). Charge it
   OFF; treat lit desktop + wdt core as the fastest drain there is.

## 8. Model that wrote this checkpoint

xiaomi/mimo-v2.6 (pro / flash / pro-ultraspeed, hot-swapped mid-session) via Hermes Agent on a custom
provider endpoint. If a different model resumes, terminology may differ; the technical facts above are
model-independent.
