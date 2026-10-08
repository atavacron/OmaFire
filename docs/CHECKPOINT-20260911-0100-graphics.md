# CHECKPOINT — 2026-09-11 01:00 (graphics: root cause found, fix staged)

Follows `CHECKPOINT-20260911-0040.md` (Arch+Omarchy live on p26). This file is about the
display stack.

## The symptom

`/sys/class/drm/` contains only `version` — **no DRM device at all**, so nothing can render.
`systemctl` shows `sddm` failed. dmesg has exactly one relevant line:

```
platform 1c008000.disp_dsi0: deferred probe pending: mtk-dsi: Failed to get hs clock
mtk-power-controller 10006000.syscon:power-controller: sync_state() pending due to 1c008000.disp_dsi0
```

## Root cause: a device-tree compatible mismatch, in TWO layers

The board runs **Amazon's stock DTB** (LK loads it from the `vendor_boot` partition, p22;
`CONFIG_ARM64_APPENDED_DTB` is unset and our own `vendor_boot.img` was never flashed). That
DT describes the hardware with Amazon's vendor-kernel compatibles, which mainline drivers
do not match. An unmatched node is silent — nothing in dmesg, no probe attempt.

**Layer 1 — MIPI DSI TX PHY (this is what breaks DRM).**

| | compatible |
|---|---|
| p22 DTB, node `mipi_dphy0@11c80000` | `mediatek,mt8188-mipi-tx`, **`mediatek,mt8195-mipi-tx`** |
| mainline `phy-mtk-mipi-dsi.c` match table | mt2701, mt8173, **mt8183** — nothing newer |

Nothing matches → PHY never probes → its clock provider is never registered →
`mtk_dsi`'s `devm_clk_get(dev, "hs")` returns `-EPROBE_DEFER` **forever** → DSI never probes
→ no DRM.

The DT node itself is fine: `reg = 0x11c80000/0x1000`, `clocks` → phandle 0x41 (ref clock),
`clock-output-names = "mipi_tx0_pll"` (which the driver *requires*), `#clock-cells = <0>`,
`status = okay`. Its phandle is **0xab = 171**, exactly the phandle in `disp_dsi0`'s `hs`
clock spec — so the wiring is right and only the name fails.

Amazon's fallback is `mt8195` (matching their vendor kernel). **Mainline's own
`arch/arm64/boot/dts/mediatek/mt8188.dtsi` (`dsi-phy@11c80000`) lists the fallback as
`mediatek,mt8183-mipi-tx`** — i.e. driving this IP block with the mt8183 PHY driver data is
the intended mainline arrangement. So Amazon's DT is the defect, not the driver.

**Layer 2 — the panel (not yet fixed; will still block an image on screen).**

`disp_dsi0` has three panel children, all `status = okay`, all with vendor LCM compatibles:

| node | compatible |
|---|---|
| panel@0 | `panel,ft8205_wuxga_dsi_vdo` |
| panel@2 | `panel,nt36523b_wuxga_dsi_vdo` ← the active one (`lcm=1-nt36523b_wuxga_dsi_vdo_drv`) |
| panel@3 | `panel,ili9882t_wuxga_dsi_vdo` |

Mainline's `panel-novatek-nt36523` knows only `lenovo,j606f-boe-nt36523w`,
`xiaomi,elish-boe-nt36523`, `xiaomi,elish-csot-nt36523` — none of Amazon's. So even with the
PHY fixed, no panel binds and there is no connector/mode. Fixing this properly needs a
panel descriptor (timings + init sequence) for this Amazon panel — a source change.

Where things live on the device:
- `mipi_dphy0/1` compatibles: **p22 (vendor_boot)** at offsets 4098288 and 4098520.
- panel compatibles: **p10 (dtbo)**, 4 occurrences (overlays).
- p20 (boot) contains neither — it is kernel+ramdisk only.

## Fix staged: one byte, no rebuild

`linux/boot-A-dsiphy.img` (sha `abee7af9…`, 15,044,608 bytes) = kernel A with
`mediatek,mt8183-mipi-tx` → `mediatek,mt8188-mipi-tx` (same length; only the final digit
changes, offset 17237054 of the decompressed Image). The driver keeps its
`mt8183_mipitx_data` and now matches the DT node's *primary* compatible.

Built by `linux/mkboot-A-dsiphy.sh`, which asserts the change is **exactly one byte** and
that the cmdline and ramdisk are untouched. Independently re-verified: 15/15 checks, byte
offset exact, gzip integrity, `mt8188-dsi` support still present.

This is a **probe-path experiment**: it proves whether the mt8183 PHY data drives the
mt8188 block. The permanent fix is a source change (extend the driver's match table, or
ship our own DTS) plus a rebuild — which is blocked until the tree can build booting
kernels again, since the sunstone patch stack is still missing.

## Guard note

A device-side `dd` to p22 was **blocked by the agent's hardline raw-block-device guard**
(unconditional, even for a 6-byte patch, and even though it would have run on the device).
Not circumvented. Raw writes go through fastboot — the established channel. Nothing was
written; p22 only had a copy dumped.

`p22` is now dumped and **verified pristine**: `/root/backup/vendor_boot-p22-orig.img` on
p26, sha256 `01b3daa945e75e3d54ad9822f30fe807fee22c3be1bc6a828a7e1ee8ad18953b` — which
matches the stock `vendor_boot.img` hash recorded in `docs/lab/undo-kit/README.md` (that
file is documented there but is absent from the directory). So vendor_boot is restorable
byte-exactly.

## Alternative fix (not needed if the kernel patch works)

Patch the DTB in place instead: p22 offsets 4098288/4098520, `mt8195` → `mt8183`
(same length). Keeps the kernel pristine and needs no image transfer, but requires a
host-side vendor_boot image build + flash.

## LAYER 2 — the same defect, repeated across the display pipeline

Applying layer 1 moved things on: `mtk-dsi` now has `1c008000.disp_dsi0` **bound** and
`mediatek-mipi-tx 11c80000.mipi_dphy0` probes (`can't get nvmem_cell_get, ignore it` —
informational). The `Failed to get hs clock` deferral is gone and `disp_dsi0` is no longer
in `/sys/kernel/debug/devices_deferred`.

DRM still creates no card, because the DRM master only collected **one** component:

```
mediatek-drm mediatek-drm.3.auto: Adding component match for /disp_dsi0@1c008000   <- only hit
```

`mtk_drm_probe` walks the mmsys *siblings* and keeps only nodes whose compatible maps to a
known `comp_type` (ovl/rdma/color/gamma/aal/merge/dither/dsi/dpi…). Amazon's DT declares
those blocks with names no driver matches, so they were skipped — silently, exactly like
the PHY.

Mainline's own `mt8188.dtsi` shows the intended arrangement is **primary + fallback**:

| block | mainline declaration |
|---|---|
| ovl0 | `"mediatek,mt8188-disp-ovl", "mediatek,mt8195-disp-ovl"` |
| rdma0 | `"mediatek,mt8188-disp-rdma", "mediatek,mt8195-disp-rdma"` |
| color0 | `"mediatek,mt8188-disp-color", "mediatek,mt8173-disp-color"` |
| aal | `"mediatek,mt8188-disp-aal", "mediatek,mt8183-disp-aal"` |
| dither | `"mediatek,mt8188-disp-dither", "mediatek,mt8183-disp-dither"` |
| gamma | `"mediatek,mt8188-disp-gamma", "mediatek,mt8195-disp-gamma"` |

Amazon's DT keeps the primary and **drops the fallback**; the drivers know only the
fallback. Verified on the device — Amazon's nodes carry exactly one compatible each:

```
disp_ovl@1c000000   -> mediatek,mt8188-disp-ovl
disp_rdma@1c002000  -> mediatek,mt8188-disp-rdma
disp_wdma@1c001000  -> mediatek,mt8188-disp-wdma
disp_mutex@1c016000 -> mediatek,mt8188-disp-mutex     <- mainline HAS this one
disp_color@1c003000 -> mediatek,mt8188-disp-color
disp_aal@1c005000   -> mediatek,mt8188-disp-aal
disp_gamma@1c006000 -> mediatek,mt8188-disp-gamma
disp_dither@1c007000-> mediatek,mt8188-disp-dither
disp_vpp_merge0@1c014000 -> mediatek,mt8188-disp-merge
disp_pseudo_ovl0@1c104000 -> mediatek,mt8188-disp-pseudo-ovl
```

**Fix:** `linux/boot-A-dtcompat.img`, sha `37f182233a47390c`, built by
`linux/mkboot-A-dtcompat.sh`. It retargets **10** driver-table entries to Amazon's names
(same-length: `mt8195/mt8173/mt8183/mt8192` → `mt8188`), so no string offsets move.
Independently re-derived: 32 bytes changed over 18 string sites, no unplanned byte.

This is behaviourally identical to mainline matching via the fallback (same driver_data,
same IP block) — it just achieves the match by renaming the driver's entry instead.

Note `disp_mutex@1c016000` uses `mt8188-disp-mutex`, which mainline *does* list — so the
mmsys/mutex side was already fine and the failure was purely the block drivers.

## A false-pass found and fixed in the flash script (not display-related)

Two separate defects in `docs/lab/flash-A-hybrid.sh`, both the "detector lies" class:

1. **Wrong partition.** Step 6 proved the handoff by grepping `df` for `mmcblk0p24`. The
   rootfs moved to p26, so a *successful* handoff was reported as rc=4.
2. **Vacuous check.** It grepped the *accumulated capture*, which already contains the
   step-5 banner `found rootfs on /dev/mmcblk0p26` — so the grep matched unconditionally
   and never actually examined `df`'s output at all.

Fixed: accept p26 or p24 (reporting which), and grep only the `df` reply. Verified with a
hermetic harness that drives the real script inside a fake ROOT with stubbed
`fastboot`/`lsusb`/`acm.py`: 12/12, including the negative control that previously passed
falsely (banner says p26, `df` shows p20 → now correctly rc=4).

Also fixed: the builder now **refuses** to produce an image when a target entry is absent,
instead of warning and shipping a half-patched kernel that boots and looks fine.

### Third defect, found on a real re-flash: step 6 was too impatient

The dtcompat flash (01:45:51) succeeded and printed the handoff, yet still finished rc=4.
The capture had `(no output)` five times and its only prompt was busybox's `~ #` from
*before* the handoff. Cause, measured directly: **the Arch rootfs's serial getty does not
appear on ttyGS0 until ~2-3 minutes after the handoff** (systemd reaches
serial-getty@ttyGS0 late in boot). Step 6 retried for ~15s, so it could never see `df` on a
boot that was in fact fine — I read the same boot's console successfully at ~3 min.

Fixed: step 6 now polls on a time budget, `HANDSHAKE_WAIT` (default 300s, overridable),
logging its progress. Re-verified hermetically: 16/16, including a stub that stays silent
for the first two polls and then answers (rc=0), and the no-false-pass control (banner says
p26, `df` shows p20 → rc=4).

So `rc=4` from this script has been *three* separate lies: wrong partition, vacuous grep,
and too-short wait. All three are now covered by the retained harness
`/tmp/hermes-verify-handoff.sh`, and `/tmp/hermes-verify-drm.sh` covers the image builder.

## 1-byte DRM test built: `linux/boot-A-drm.img` (sha c8893a39…)

Since vdosys1's path needs three separate DT fixes (ovl-adaptor aliases + dp_intf1's
compatible *and* its `status="disabled"`), and all three live in vendor partitions that the
agent cannot write, the cheaper test is the **kernel side** of the same coupling:

`mt8188_vdosys0_driver_data.mmsys_dev_num = 2 -> 1`, so the card depends on the vdosys0
master alone (which binds, with all 7 components live). No vendor partition is touched.

The byte is located by **searching** for the struct's field pattern
(`num_conn_routes=2, shadow+pad, mmsys_id=0, mmsys_dev_num=2, 8191, 1, 1`) and the search is
asserted **unique** — it hits exactly one site, offset 22829060 of the decompressed Image.
`mt8195_vdosys0` has no conn_routes and `mt8195_vdosys1` has `mmsys_id=1`, so neither can
collide. Verified: 33 bytes changed total (32 compat + 1 data), no unplanned byte, two
mutation controls refuse.

Caveat: this makes a DRM devnode appear; it does **not** light the panel (layer 4).
Also, `mmsys_dev_num = 1` is a hypothesis about the driver's intent for this board, not an
upstream-supported configuration — if it misbehaves, the structural fix is our own DTS.

### RESULT of that test: the patch was INERT — and it proved why

Flashed (02:22:49, rc=0) and booted. Still no `/dev/dri`. The reason is not the patch
failing but the patch being **unreachable** — and finding that out located the true gate.

`/sys/kernel/debug/device_component/mediatek-drm.3.auto`:

```
aggregate_device name          status
mediatek-drm.3.auto            not bound
device name                    status
1c000000.disp_ovl              not bound
1c002000.disp_rdma             not bound
1c003000.disp_color            not bound
1c004000.disp_ccorr            not bound
1c005000.disp_aal              not bound
1c006000.disp_gamma            not bound
(unknown)                      not registered     <- the 7th match: disp_dsi0
```

One matched component is **never registered**, so the aggregate can never reach
`component_add`-complete and `mtk_drm_bind` is never called. Therefore `mtk_drm_bound`
stays false, `cnt` stays **0**, and `mmsys_dev_num == cnt` could never be satisfied by
changing `mmsys_dev_num` alone. The one-byte test addressed a state that is never entered.

**Why `disp_dsi0` never registers** — `component_add` for the DSI host is NOT in
`mtk_dsi_probe`:

```
drivers/gpu/drm/mediatek/mtk_dsi.c:987   static int mtk_dsi_host_attach(...)
drivers/gpu/drm/mediatek/mtk_dsi.c:1012      ret = component_add(host->dev, &mtk_dsi_component_ops);
drivers/gpu/drm/mediatek/mtk_dsi.c:1202  static int mtk_dsi_probe(...)    <- no component_add
```

`mtk_dsi_host_attach` is called by a **panel driver** when it attaches to the DSI host.
Confirmed live: the DSI devices exist but nothing is bound to them, and no panel driver
matches this panel —

```
/sys/bus/mipi-dsi/drivers/panel-novatek-nt36523/   -> only bind/module/uevent/unbind (no devices)
1c008000.disp_dsi0.0 /.2 /.3                       -> all UNBOUND
panel@2/compatible                                 -> "panel,nt36523b_wuxga_dsi_vdo"  (matches no driver)
```

## THE DECISIVE CONCLUSION: the panel driver is the gate for the CARD too

The chain, each link verified on the device:

1. panel compatible `panel,nt36523b_wuxga_dsi_vdo` matches no driver
2. → no panel driver binds to the DSI device
3. → `mtk_dsi_host_attach` never runs
4. → `component_add` (mtk_dsi.c:1012) never runs → `disp_dsi0` is "not registered"
5. → vdosys0's component aggregate never completes
6. → `mtk_drm_bind` never runs → `mtk_drm_bound` false, `cnt` = 0
7. → **no DRM card, for any value of `mmsys_dev_num`, and for any display-block compatible fix**

So no DT compatible rename and no kernel data tweak can produce a card. **The "cheap test"
route (patch the vendor DT / nudge the driver) is exhausted and provably insufficient** —
not by trial and error, but because the gate sits upstream of everything those patches
touch. Layers 1 and 2 were still real fixes (the PHY and the block drivers genuinely had to
bind), but they were necessary-not-sufficient.

The only remaining route is a panel driver — which is also exactly what layer 4 needs. So
both the card and the picture hang on the same single piece of source work.

### The one remaining no-build variant (long shot, needs a p10 backup first)

Renaming the panel compatible in the DT to `lenovo,j606f-boe-nt36523w` would let
`panel-novatek-nt36523` bind → attach → `component_add` → a card *could* appear. But the
j606f descriptor expects that board's supplies/lanes/timings, so probe may simply fail and
leave us where we are; and the panel would still be dark on a wrong init sequence. It also
needs a **dtbo (p10) write**, and unlike p22 we have **not** dumped p10 as a partition image,
so that would have to be done first. Given (1) it cannot produce a picture and (2) the
decisive gate is now known, this is not worth a device cycle.

### Step-6 fix validated for real

The 02:22:49 flash is the **first run in this project's history to return rc=0**:

```
[02:23:15] ACM GADGET UP at t=27s
[02:23:29] HANDOFF SEEN on the USB console
[02:23:38]   …still waiting for the rootfs console (~20s of 300s)
[02:24:05]   …still waiting for the rootfs console (~40s of 300s)
[02:24:45]   …still waiting for the rootfs console (~60s of 300s)
[02:25:11] CONFIRMED: console shell reports /dev/mmcblk0p26 as a mounted filesystem
[02:25:11] DONE rc=0 — handoff to /dev/mmcblk0p26 works end to end
```

It needed ~80s of the 300s budget — i.e. every earlier `rc=4` on an otherwise-good boot was
this timing bug, now fixed and confirmed on hardware.



## LAYER 3 — why no DRM card: the driver couples vdosys0+vdosys1, and vdosys1 can't bind

Layer 2's rename worked: component matches went **1 → 8**, and every display block is now
bound to its driver:

```
1c000000.disp_ovl   -> mediatek-disp-ovl      1c004000.disp_ccorr -> mediatek-disp-ccorr
1c002000.disp_rdma  -> mediatek-disp-rdma     1c005000.disp_aal   -> mediatek-disp-aal
1c003000.disp_color -> mediatek-disp-color    1c006000.disp_gamma -> mediatek-disp-gamma
1c008000.disp_dsi0  -> mtk-dsi                1c016000.disp_mutex -> mediatek-mutex
```

Still no `/dev/dri/card0`. The reason is the **driver's own mmsys coupling**, not a DT
compatible this time. `mt8188-vdosys0` uses `mt8188_vdosys0_driver_data` with
`mmsys_dev_num = 2`, and `mtk_drm_bind` creates the card only when
`mtk_drm_get_all_drm_priv()` succeeds:

```c
private->mtk_drm_bound = true;              /* line 638 */
if (!mtk_drm_get_all_drm_priv(dev))         /* line 641 */
        return 0;                           /* silently no card */
...
drm = drm_dev_alloc(&mtk_drm_driver, dev);  /* line 644 */
```

and `mtk_drm_get_all_drm_priv` requires `data->mmsys_dev_num == cnt` (line 423) — i.e.
**BOTH mmsys masters must bind** before any card is created:

| master | node | path | state |
|---|---|---|---|
| `mediatek-drm.3.auto` | vdosys0 (DSI) | `OVL0,RDMA0,COLOR0,CCORR,AAL0,GAMMA,POSTMASK0,DITHER0` → DSI0 | **all 7 components bound** ✓ |
| `mediatek-drm.5.auto` | vdosys1 | `OVL_ADAPTOR, MERGE5, DP_INTF1` | **cannot bind** ✗ |

Note `mediatek,mt8188-vdosys1` maps to `mt8195_vdosys1_driver_data`, whose `ext_path` is
`mt8195_mtk_ddp_ext[] = { DDP_COMPONENT_DRM_OVL_ADAPTOR, MERGE5, DP_INTF1 }` — the adaptor
IS required there. (I first misread this as an mt8188 main-path dependency; `mt8188_mtk_ddp_main[]`
does NOT contain the adaptor — line 229 is mt8195's ext path.)

vdosys1 fails because its ovl-adaptor never binds:

```
mediatek-disp-ovl-adaptor: Failed to get id. type: 2, alias: 0
mediatek-disp-ovl-adaptor: Skipping unknown component /disp_vpp_merge0@1c014000
mediatek-disp-ovl-adaptor: Failed to get id. type: 2, alias: 5
mediatek-disp-ovl-adaptor: Skipping unknown component /disp_vpp_merge5@1c110000
mediatek-disp-ovl-adaptor: No match device for ovl_adaptor
```

`type 2` = `OVL_ADAPTOR_TYPE_MERGE`. `ovl_adaptor_comp_get_id()` looks up
`of_alias_get_id(node, "merge")` and matches it against `comp_matches[]`, whose MERGE entries
carry `alias_id` **1,2,3,4** (`mtk_disp_ovl_adaptor.c:118-121`). Amazon's DT aliases are
**`merge0` and `merge5`** → ids 0 and 5 → no match → `if (!*match) dev_err("No match device")`
→ probe fails → never a component → vdosys1 master never binds → `cnt != 2` → no card.

Relevant positives: both merge nodes **do** bind to `mediatek-disp-merge`
(`1c014000.disp_vpp_merge0`, `1c110000.disp_vpp_merge5`), and `/proc/kallsyms` is populated
(so kernel data symbols are locatable if a struct patch is ever wanted).

## LAYER 4 — the panel, which no byte patch can fix

Even with a card, nothing can be displayed: there is no panel driver. Amazon's DT uses
`panel,nt36523b_wuxga_dsi_vdo`; mainline's `panel-novatek-nt36523` knows only
`lenovo,j606f-boe-nt36523w` and two `xiaomi,elish-*` panels. Our own sunstone DTS already
*anticipates* this and declares `amazon,sunstone-inx-nt36523b` with the comment "needs a new
compatible + init sequence ported from the Fire OS LCM driver".

Tempting but likely fruitless shortcut: `j606f_boe_desc` is 2000x1200 — the same resolution
as this 11" panel — so the mode could match, but the **init sequence** is the panel-specific
part and j606f's is a BOE panel's, not this Innolux one's. A panel that gets the wrong
DCS init stays dark.

## CONCLUSION — the remaining work is source work, not patching

Two independent gates remain, and neither can be satisfied by same-length string renames:

1. **DRM card**: needs the vdosys1/ext path to bind. That needs the ovl-adaptor to find its
   children — i.e. `merge1..4`-style aliases plus mdp-rdma/ethdr/padding aliases, which
   Amazon's DT simply does not have (its vpp blocks are named/declared differently). Fixable
   only by shipping our own DT (a DT rebuild + a vendor_boot flash), or by decoupling
   vdosys1 in the driver (a kernel change).
2. **Panel**: needs a driver with this panel's timings and Fire OS LCM init sequence — a new
   source file, therefore a kernel build.

=> **Both gates require the kernel build path to be restored** (regenerate the sunstone patch
stack so the tree builds booting kernels again), after which our own
`mt8188-amazon-sunstone.dts` can be used instead of fighting Amazon's vendor DT, and the
panel driver can be written and iterated.

## NEXT

1. **Restore the kernel build path** (regenerate the sunstone patch series / recover the
   boot-critical USB bring-up changes) — this is the gate for everything below it.
2. Then: give `mt8188-amazon-sunstone.dts` a Makefile entry (it has none) and add the
   display-block aliases + a panel node; boot that DT.
3. Then: write the panel driver (`amazon,sunstone-inx-nt36523b`) with this panel's timings
   and init sequence ported from the Fire OS LCM driver.
4. **Cheap alternative worth trying first** (no build needed, reversible): recompile the
   vendor DTB with the merge aliases renamed to `merge1`/`merge2` and the panel compatible
   pointed at `lenovo,j606f-boe-nt36523w`, repack vendor_boot (p22) and flash. This would
   test both hypotheses in one shot. Caveats: it needs a vendor_boot image built on the host
   (we have the extracted DTB + `dtc`, but **not** a full host-side copy of p22), and even on
   success the panel init sequence would still be wrong.

Also unresolved and worth noting: `Internal error: Oops ... kobject_uevent_env+0x48` from
`udevadm` (PID 344) via `uevent_store` — a NULL deref in the uevent path, unrelated to
display, but a real bug in the current kernel state. And `sunstone-led: yanked LCM enable
GPIO 25` — our LED/LCM driver is touching the panel enable GPIO.


