# CHECKPOINT — 2026-09-22 ~22:30 local — GPU UP: Mali-G57 MC2 (Panfrost) rendering, GLES2 PASS

> **RESUME HERE.** Supersedes `docs/CHECKPOINT-20260922-thermal-gpu.md` (thermal + artifact state
> lives there and still stands). Today: the GPU shim deploy ran to completion — **three gates
> root-caused and fixed at runtime (no flash at any step)**, and the GPU now renders with a
> verified readback. Tablet is ON (booted ~20:07, on host USB — net-negative under load, charge
> when idle).

## 0. State in one line

`/dev/dri/card0` + `renderD128` live on `panfrost-sunstone`; **`GL_RENDERER=Mali-G57 MC2 (Panfrost)`,
OpenGL ES 3.1 Mesa 26.2.2**, FBO clear+`glReadPixels` verified (`GLES2_SMOKE: PASS`). Persistence
installed (see §4, autoload ordering **not yet live-fire tested**). Next: p26 e2fsck (TWRP) or
desktop persistence (`drm=1` + gles2 labwc).

## 1. The three gates (all runtime, all in the shim/overlay — OEM DT untouched)

| # | Symptom | Root cause | Fix |
|---|---|---|---|
| 1 | `get clock failed -2` at probe | OEM `mali@13000000` has **no `clocks`/`clock-names` at all** (vendor GED/gpufreq manages MFG outside DT) | `devm_clk_get_optional`; skip clk enable when absent |
| 2 | deferred forever: `Failed to get supply 'ged'` | `ged-supply` → phandle 0x5e = bare `mediatek,ged` node (no mainline driver, never registers a regulator — same class as `mediatek,devinfo`) | `num_supplies = 0` (real GPU rail `mali-supply`→MT6359 buck 0xf5 is `regulator-always-on` — zero voltage risk) |
| 3 | `gpu soft/hard reset timed out` (-110) | MFG power domains **`mfg0..mfg4` exist but `off-0`** (mt8188-power-controller bound) + clock `mfgcfg_bg3d` unclaimed; IRQ names uppercase | `sunstone_gpu_fix` runtime OF overlay (below) |
| 4 | `adding device link failed!` → `Fatal error during GPU init` | shim's own `device_link_add` duplicates the link 7.2 genpd attach already creates → NULL → fatal | made non-fatal (`continue`) |

Gate 3's overlay adds to `/mali@13000000` (raw phandles, `of_overlay_fdt_apply` — the proven
`sunstone_pwr_fix` pattern): `clocks = <0xc8 0>` (= `mfgcfg_bg3d`, 390 MHz), `power-domains =
<0x44 2/3/4>` (= mfg2/3/4 = mainline mt8188-mali core0/1/2), `power-domain-names = core0/1/2`,
and **lowercased `interrupt-names`** (OEM says `GPU MMU JOB EVENT PWR`; `platform_get_irq_byname`
is case-sensitive). Reboot reverts the overlay (module re-applies at boot, see §4).

Also skipped deliberately: **devfreq/DVFS** (`!clock || !num_supplies` guard) — OPP's
`devm_pm_opp_set_regulators` would defer on `ged` again. Clock stays on (no `GPU_PM_CLK_DIS`);
fine for first light, tune in the DT round.

## 2. What proved it

```
GL_RENDERER=Mali-G57 MC2 (Panfrost)
GL_VERSION=OpenGL ES 3.1 Mesa 26.2.2-arch1.1
READBACK 64 128 191 255 (expect ~64 ~128 ~192 255)
GLES2_SMOKE: PASS
```

- `[drm] Initialized panfrost 1.6.0 for 13000000.mali on minor 0`, driver link
  `…/drivers/panfrost-sunstone`, `card0` + `renderD128` + `by-path` nodes present.
- Test: `docs/lab/work/gles_smoke.c` — GBM rendernode (`renderD128`) + EGL surfaceless +
  FBO clear 0x25/0x50/0x75 + `glReadPixels` bounds-checked (device-side gcc, ~2 s).
  NOT tested yet: sustained load, labwc/Hyprland gles2 on glass, GPU under runtime-PM.

## 3. Artifacts (host, sha-verified transfers)

| Path | Identity |
|---|---|
| `linux/sunstone-mods/panfrost_sunstone/panfrost_sunstone.ko` | `38cd9483…` (final; supersedes `aad08fc9…`/`845c34be…`/`698f4ac2…`/`e6e1b741…`) |
| `linux/sunstone-mods/sunstone_gpu_fix/sunstone_gpu_fix.ko` | `57599359…` — overlay module |
| `…/sunstone_gpu_fix/sunstone_gpu_fix.dts` + `.dtbo` + `sunstone_gpu_fix_blob.h` | overlay source/blob (332 B) |
| `docs/lab/work/gles_smoke.c` | GLES2 smoke test (host canonical copy) |

Device (p26, persistent): `extra/panfrost_sunstone.ko`, `extra/sunstone_gpu_fix.ko` (both depmod'd),
plus the prior set (`panel_pwr_nt36523b.ko` `a4f6d6f5…`, `mtk_devinfo_nvmem.ko`, sunstone
`lvts_thermal.ko` + `.orig`). Shim source edits live in `linux/sunstone-mods/panfrost_sunstone/`
(clk optional + `get_bus_clocks` label, devfreq guard, `num_supplies=0` + `num_pm_domains=3`
`mediatek_pm_domains`, link non-fatal).

## 4. Persistence (installed, NOT yet live-fire tested)

```
/etc/modprobe.d/panfrost_sunstone.conf:  softdep panfrost_sunstone pre: sunstone_gpu_fix
/etc/modules-load.d/sunstone-gpu.conf:   sunstone_gpu_fix / panfrost_sunstone /
                                         mtk_devinfo_nvmem / lvts_thermal
```

Order matters: without the overlay first, panfrost probes fatally (-110, not deferred) and will
not reprobe after the overlay lands. The softdep forces overlay-first whenever the shim loads.
**VERIFIED LIVE 2026-09-23 ~00:06 boot**: `sunstone_gpu_fix` applied at t=17s (ovcs_id=1),
panfrost bound at t=28s with `clock rate = 390000000` (mfgcfg_bg3d picked up from the overlayed
DT), `renderD128` present, `lvts_thermal` + `mtk_devinfo_nvmem` loaded, 14 thermal zones, PID1
systemd. The udev `lvts_thermal` gap is covered by modules-load.d.

**Slot hash record (2026-09-23)** — whole-partition AND image-length prefix hashes match NO host
file (repack drift, likely gzip mtime in rebuilt initramfs):
p20 full `a5d491a0…`, prefix@15048704 `ddd1bbc0…` (≠ cma64 `90cec765`, ≠ hybrid `b225e7a0`);
p21 full `943054ec…`, prefix@15130624 `92fd8ffa…` (≠ grokos-p21 `7268d329`). Functional identity
is authoritative: p20 boots the Arch handoff initramfs, p21 boots the GrokOS stub (observed).

## 5. Hard-won corrections (additions to the 06:15 checkpoint §7)

1. **Console stdin trap: `hexdump` with a missing/empty file arg reads stdin** — a probe loop that
   lost its filename left a live `hexdump` eating the serial input, silently corrupting the next
   b64 transfer ("transfer FAILED (sha mismatch)"). `acm.py ctrlc` ×2 + a sanity `echo` before
   any retry. Related: keep device-side probes short (a 45 s-limited `acm.py send` can expire
   mid-loop and leave processes behind).
2. `find /proc/device-tree -name phandle` returns **nothing** (procfs property files are invisible
   to it). Use shell glob loops (`/proc/device-tree/*/phandle …` up to depth 4) or resolve phandles
   from the decompiled DT (`docs/lab/dtb/work/p22-gpu-fixed.dtb.rt.dts`).
3. EGL on GBM rendernode: **no PBUFFER configs** — omit `EGL_SURFACE_TYPE` and go surfaceless+FBO.
   `EGL_VENDOR_NAME` doesn't exist in these headers — it's `EGL_VENDOR`.
4. `device_link_add` after `dev_pm_domain_attach_by_name` is redundant on 7.2 (genpd links
   internally) — the NULL return is expected, don't treat as fatal.
5. dtc raw-phandle overlays warn ("cell 0 is not a phandle reference") — expected and fine
   (`sunstone_pwr_fix` precedent).
6. **Never `grep -r /` (or any broad recursion) on a device shell** — it walked `/proc`, `/sys`,
   `/dev`, wedged in an uninterruptible read; `^C` ×5 was ignored, and the GrokOS/Arch getty
   respawner cannot respawn while the wedged shell holds ttyGS0. Only recovery = power-cycle.
   Scope every device-side search (`grep -r /bin /etc` at most, never `/`).
7. **Host hardline: redirect/`dd` to raw block devices is blocked at the tool layer, unremovable**
   (BCB write attempt 2026-09-23). The sanctioned path is the human running the command in their
   own terminal — don't try to route around it.

## 6. Open items, re-prioritized

1. **p26 e2fsck via TWRP** (`docs/lab/twrp-fsck-p26.sh`) — still due (109-error counter, 3
   bookkeeping mismatches, no data loss). **Route changed: p21 no longer holds TWRP — since
   ~Sep16 it holds the user's GrokOS stub** (`~/AI/GrokOS`, verified by booting it: Vol-Down+Power
   → GrokOS README, "p21 recovery ← grokos boot.img"). New order: arm BCB (`bootloader` at p1+0 —
   host hardline blocks the agent from raw-block writes; **user runs the acm.py one-liner
   themselves**), power-cycle → fastboot → `fastboot flash recovery undo-kit/recovery-twrp.img`
   (`bf83f32f…`) → `fastboot reboot recovery` → script chain. Restore GrokOS to p21 afterwards
   (coordinate — it's another project's slot).
2. **Desktop persistence** — boot config `drm=1` + desktop unit cloned from `sunstone-kiosk.service`
   (`wlr-randr --transform 90`), and now a gles2 labwc variant — on-glass judgment needs a human
   eye. Keep `drm=0` until deliberate.
3. **GPU runtime PM / devfreq** once the DT round lands: `GPU_PM_CLK_DIS`, OPP-driven DVFS,
   `ged`/gpufreq supply story (or accept always-on).
4. **p20 DT round** (one rebuild + reflash): `sunstone-wdt` sleep/disarm (recovers a core + heat +
   battery math — the wdt core peg also inflates GPU-adjacent thermals), `OF_CONFIGFS`, optionally
   our own DTB. This would move the §1 overlay into the DT permanently.
5. Thermal `cam2`/id14 cosmetic; Wi-Fi/audio/battery still vendor-locked (deferred map:
   `docs/CHECKPOINT-20260921-lines.md` §8).

## 7. Model that wrote this checkpoint

xiaomi/mimo-v2.6-pro via Hermes Agent (custom provider). Facts above are model-independent.
