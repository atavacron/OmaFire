# Research — MT8188 Panfrost (2026-09-07)

**Status:** Partial (cited; some Chromebook runtime logs not inspected).  
**Workflow:** `deep-research` (MT8188 Panfrost).  
**Does not change CHECKPOINT next unique.** On-device next is still flash **0024** ACM getty. This is the parked Panfrost fork.

Full cited report: session scratch `workflows/wf_01a07e408ae87eb0b3d481789aeb7aa6/scratch/report.md`.

## Direct answer

Mainline Panfrost on MT8188 Ciri/Geralt binds `gpu@13000000` with BG3D clock, named MFG2–MFG4 domains (`core0`–`core2`), and `mali-supply` on the GPU node. There is no `mediatek,gpufreq`. Amazon sunstone leaves those clocks and MFG leaves on `gpufreq`.

The local `platform_device_alloc("panfrost-pd")` path is a **dead end**. `0011` sets `vdev->dev.parent = mali` then `device_link_add(mali, vdev, …)` — a parent→child link, which `device_link_add()` must reject. 0022 (drop `DL_FLAG_RPM_ACTIVE`) and 0023 (`pm_runtime_get_sync` succeeded) cannot fix that. Same kmsg on 0021–0023: `platform panfrost-pd.0: adding device link failed!`.

Only Panfrost creates `/dev/dri/renderD*`. Vendor kbase is `/dev/mali0` (not a DRM render node). TWRP SETCRTC on `card0` is mediatek-drm scanout.

## Next unique on this fork (not 0024)

Stop allocating `panfrost-pd` with parent=mali. Overlay onto `mali@13000000` (Ciri-style `&gpu`) what `mt8188.dtsi` already has:

- compatible `mediatek,mt8188-mali`, `arm,mali-valhall-jm`
- `clocks = <&mfgcfg CLK_MFGCFG_BG3D>`
- `power-domains` MFG2/3/4 named `core0`/`core1`/`core2`
- interrupt-names `"job","mmu","gpu"`
- a `mali-supply` analog of Geralt `mt6359_vproc2`

Then take stock `dev_pm_domain_attach_by_name`, not another virtual-PD patch. If a virtual supplier is still required, register it with **no parent** (like `genpd_dev_pm_attach_by_id()`).

Do not re-flash 0021–0023. Do not flash lk / preloader / tee / vendor_boot / boot.

## Open

- Exact regulator for `mali-supply` on sunstone (vendor node has `ged-supply`, not `mali-supply`).
- Overlay vs OF fixup on the live vendor FDT (do not flash `vendor_boot`).
- Whether mfgcfg register access needs MFG0/MFG1 powered (mfgcfg DT has no power-domain).
