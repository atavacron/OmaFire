# CHECKPOINT — 2026-09-15 (DRM card gate re-diagnosed → one data field; runtime unlock module)

Resume from this file. Supersedes `CHECKPOINT-20260915-resume.md` §4 items 1–2 (the
vdosys1/ethdr route) with a source-level finding that closes the card gate a different way.

## 0. State in one line

Tablet ON (Arch+Omarchy p26, `/dev/ttyACM0` `0525:a4a7`, uptime 12 h 35 m), touch **3 HID
nodes**, boot `drm=0`, **no card**; p10 = attempt 3 (`414dbdeb…`), p20 = kernel A
(`boot-A-patched.img` `51c43146…`). **Heap: 8 bytes written out of bounds in two places by a
buggy first load of the new module (§3) — power cycle required to clear RAM.**

## 1. THE CARD GATE, SOLVED IN SOURCE (new, this session)

The old resume sheet said the remaining routes were (a) create the vdosys1 power domain or
(b) "break the `mtk_drm_get_all_drm_priv` rendezvous". Route (b) is now fully characterised
and needs **no kernel rebuild and no flash** — one field, applied at runtime.

`mtk_drm_bind()` (`mtk_drm_drv.c:624-643`):

```c
private->mtk_drm_bound = true;                 /* line 638 — set BEFORE the check */
if (!mtk_drm_get_all_drm_priv(dev))            /* line 641 */
        return 0;                              /* no error, no card, by design */
```

`mtk_drm_get_all_drm_priv()` (line 374) counts masters with `mtk_drm_bound == true` and
requires `drm_priv->data->mmsys_dev_num == cnt`. Live: `mediatek-drm.3.auto` (vdosys0) binds
and sets the flag; `mediatek-drm.5.auto` (vdosys1) can never bind (its only claimable child,
ethdr, needs the non-existent vdosys1 power domain). So **cnt == 1 vs mmsys_dev_num == 2**.

Verified live this session (all fresh evidence):

* DT: mmsys nodes are `syscon@1c01d000` (`mediatek,mt8188-vdosys0`, `syscon`) and
  `syscon@1c100000` (`…-vdosys1`) → both match `mtk_drm_of_ids` → `.3.auto` / `.5.auto`
  are their registered `mediatek-drm` children (`platform_device_register_data`,
  `mtk-mmsys.c:440`), and the counting loop iterates their siblings for `mtk_drm_of_ids`
  matches — exactly 2 sites, 1 bound.
* `syscon@1c01d000` has **no** `ports`/`port` child → `of_graph_is_present()` is false →
  `private->data` is the `static const` table entry, `main_path = mt8188_mtk_ddp_main`.
* `mt8188_mtk_ddp_main` = OVL0, RDMA0, COLOR0, CCORR, AAL0, GAMMA, **POSTMASK0, DITHER0**;
  routes `{0→DP_INTF0}, {0→DSI0}`. The panel sits on this MAIN path → **vdosys0 alone is
  sufficient; no vdosys1 block is touched** (route (b)'s precondition, now checked in source).
* DITHER0/POSTMASK0 are *not* `component_match_add`ed (they have no separate platform driver —
  `mtk_drm_drv.c:1164-1181` lists only AAL/CCORR/COLOR/GAMMA/MERGE/OVL/OVL_2L/OVL_ADAPTOR/
  RDMA/DP_INTF/DPI/DSI), which is why the live master shows exactly **7** matches
  (ovl, rdma, color, ccorr, aal, gamma, dsi0) — not a defect, and not a missing-node defect:
  those two blocks are initialised inline by `mtk_ddp_comp_init()` and their `comp_node[]`
  entries are set, so `mtk_crtc_create()`'s "component %d is disabled or missing" early-return
  is **not** triggered.
* `mt8188_vdosys0_driver_data` located in the built image (decompressed `boot-A-patched.img`
  kernel): struct at decompressed offset 22 828 992, `main_len=8, ext_len=0, third_len=0,
  num_conn_routes=2, mmsys_id=0, mmsys_dev_num=2, max 8191, min 1/1`, next struct at +80
  (`mt8192_mmsys_driver_data`, main_len 9/ext_len 3) → `sizeof == 80` confirmed on the image
  AND by a host compile of the header layout (offsets 56/60/64/68/72/74/76).
* The 2026-09-11 "1-byte patch was INERT" result is **stale, not falsified**: it was measured
  when `disp_dsi0` was unregistered so bind never ran (cnt 0). Today the panel driver exists,
  `.3.auto` is bindable, and live `device_component/mediatek-drm.3.auto` shows the master
  `not bound` only because the DSI component has not been registered yet (drm=0 boot).

Expected chain once the field is 1: insmod panel with `drm=1` → `mtk_dsi_host_attach` →
`component_add(dsi0)` → master bind → `mtk_drm_kms_init` → `component_bind_all(vdosys0)`
→ `mtk_crtc_create(CRTC_MAIN)` → card + fbdev → panel `prepare` (349 DCS writes) on first
modeset.

## 2. THE DELIVERABLE (runtime, reversible — no flash)

`linux/sunstone-mods/sunstone_drm_gate/` — repoints `private->data` (a heap field of the
`devm_kzalloc`'d `struct mtk_drm_private`) at a module-owned 80-byte copy of
`mt8188_vdosys0_driver_data` with `mmsys_dev_num = 1`. `.rodata` is never written; reboot
restores stock behaviour. Ship with `docs/lab/deploy-module.sh`.

Safety in the final build: every read/write bounded to the private object
(first 4096 B); the field is identified by a **full 80-byte semantic fingerprint**
(main_path kernel addr, main_len 8, ext/third 0, conn_routes present + count 2, mmsys_id 0,
mmsys_dev_num 2, 8191/1/1), match must be unique; `mmsys_dev_num` must be exactly 2 before the
swap; the swap is read back and re-verified, and rolled back on any mismatch.

## 3. INCIDENT — first load of the module wrote 8 bytes out of bounds (my bug)

Load 1 (sha `6e1c4d3a…`) logged the match and the swap, but the *write* used the loop's
post-exit counter instead of the matched offset: `*(void **)(priv + off)` with `off == 8192`
while the private struct is **2560 B** (48 + 62*8 + 62*32). So 8 bytes were written at
`priv+8192` in **both** `mediatek-drm` privates — one slab object past the allocation, i.e.
into a neighbouring kmalloc-4096 object. The originals are unrecoverable in RAM.

Evidence it happened: `data=… at priv+8192` in both lines (8192 = the loop's exit value, not the
match offset); the log's `data=ffffd237f64457c0` is a **linear-map** address, not the `0xffff8000_8…`
kernel-image address of the real table entry — so the match itself was also spurious (read
beyond the object, which load 1 also did: `SCAN_LIMIT 8192` > the 2560 B struct).

Collateral check: no new dmesg warning/oops, touch still 3 nodes, memory normal, system fully
responsive over the console. Risk is latent, not observed. **Recommendation: power cycle before
any further experiment** (a power cycle also clears the heap) — `reboot` from the shell is still
forbidden (shutdown hang). Load 1's module is not resident (its `init` returned `-ENODEV`).

Fixes in the final build (sha `73659b6c…`): the primary probe is the known offset 2528, the
fallback scan is bounded to the object (4096 B) and requires the full fingerprint, the write
uses the **matched** offset, and a read-back verification (with automatic rollback) was added.

## 4. NOT the desktop yet — the second gate is the GPU

`/dev/dri` does not exist at all and `/sys/bus/platform/drivers/panfrost/` has **no bound
device**: the vdosys0 card would give `/dev/dri/cardX` + fbdev (a console picture), but
Hyprland/sddm need a DRM **render** node (GL) — `sddm.service` is currently `failed` for
exactly that reason. So "the desktop" = card (this work) **and** panfrost (separate parked
thread: patches 0010/0011/0022-0032, `p22` vendor_boot DT stay stock).

## 5. Resume order

1. Power-cycle (hold power 10–15 s, then power on). Console back at ~90 s.
2. `bash docs/lab/deploy-module.sh linux/sunstone-mods/sunstone_drm_gate/sunstone_drm_gate.ko`
   → expect one `priv+2528 -> …(mmsys_dev_num 2 -> 1, read back = 1)` line for
   `mediatek-drm.3.auto` and a "not the vdosys0 master" line for `.5.auto`.
3. `rmmod panel_pwr_nt36523b; insmod /lib/modules/7.2.3-dirty/extra/panel_pwr_nt36523b.ko drm=1`
4. Watch: `ls /dev/dri/ /sys/class/drm/`, `dmesg | tail -60` (want `mtk_drm_kms_init` /
   `[drm] Initialized mediatek`, no `Need at least one OVL device`, no `Not creating crtc`).
5. Card present → panel `prepare` + first modeset; then `systemctl start sddm` (will fail
   without panfrost) and/or check fbdev/console output on the panel.
6. Fallback if the runtime swap does not produce a card: the same one-byte change in the
   kernel image (`linux/mkboot-A-drm.sh` shape, but built on top of `boot-A-patched.img`) →
   p20 flash (needs buttons; rollback = re-flash `boot-A-patched.img`).

## 6. Guardrails unchanged

Never `reboot` from the shell. Console via `docs/lab/acm.py send …` only, bounded, one reader.
Never write p3/p4/p5/lk/preloader; device writes via fastboot/TWRP only. Do NOT flash
`401a42fa…` (boot freeze) or any SHA on the old §0 list. Boot stays `drm=0`.
