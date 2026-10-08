# CHECKPOINT — 2026-09-15 (card gate re-diagnosed; p10-disp.img built, NOT flashed)

Resume from this file. It supersedes `CHECKPOINT-20260914-touch-attempt3.md` §7 item 1
(the dtbo plan there was written against stock-mainline tables and is stale — see §2).

## 0. UPDATE 2026-09-15 ~02:00 — attempt 1 (compat+alias) flashed, falsified, cause found

`p10-disp.img` `2d0b2630…` flashed rc=0 (fastboot), booted, console on p26. Live tree:
ethdr dual compatible (mt8195 first) ✓, `/aliases/ethdr0` ✓, merge5 dual ✓, **touch
still 3 nodes** ✓. But: ethdr driver matched yet **probe failed -110**, adaptor still
childless (old merge skips only, no ethdr line — it deferred at 14.5s waiting for the
ethdr *device* and never woke).

Root cause: ethdr's `power-domains = <&power-controller VDOSYS1>` refers to a domain
that does not exist — `pm_genpd_summary` has vdosys0 but **no vdosys1** (scpsys patch
0021 skips non-MFG subdomains). `mtk_ethdr_probe` itself never touches power/clocks
beyond iomap + optional gets, so the -110 comes from outside the probe (supplier
attach). `clk-mt8188-vdo1` is bound, so clocks are plausibly fine.

New image `p10-disp.img` **`401a42fa8f32fa7455f559073e9b65ee28f86cef82566cfff34d8`**
(+905 B/entry, same guards) adds to fragment 116 an EMPTY `power-domains;` property,
which replaces the base's phandle list; `genpd_dev_pm_attach` attaches only on count
exactly 1 (pmdomain/core.c:3457), count 0 → skip → probe proceeds. (A
`/delete-property/` directive was tried first and is a NO-OP here: dtc silently drops
it compiling a detached overlay, rc=0 — same hazard class as the old placeholder
lesson. The builder asserts the surviving form instead.)
**NOT flashed** — resume at §4 with this image.

## 5. UPDATE 2026-09-15 ~02:05 — 401a42fa BOOT HANGS pre-handoff (box frozen, n=1)

Flash rc=0, `fastboot reboot`, gadget `0525:a4a7` at t=27s (normal timing) — then
**zero console output in 20 reads over 4 min, plus 6 min of spaced `send` probes:
no initramfs banner, no shell, gadget still enumerated.** Signature: freeze between
gadget-setup and rootfs handoff (banner never printed → hang is kernel/initramfs
stage, not systemd/p26).

Best-fit cause: the empty `power-domains;` worked — ethdr now probes early, adaptor
claims it, vdosys1 binds, `mtk_drm_kms_init` runs against **unpowered vdosys1/ethdr
hardware** and the SoC freezes (bus hang in a boot-ordered path takes initramfs with
it). Ruled out: overlay-apply failure (that leaves console alive, touch dead — the
opposite of observed); dirty-p26 (banner precedes any p26 mount). n=1, but the delta
vs the good 2d0b boot is exactly this fragment, and each hung boot costs an unclean
p26 shutdown, so NO determinism re-test: roll back first.

Rollback (needs operator buttons; box is frozen, no channel):
1. Power-hold 10–15 s (force off).
2. Vol-Down+Power → Recovery → "reboot to bootloader".
3. Host: `PART=dtbo IMG=$PWD/docs/lab/undo-kit/dtbo.img bash docs/lab/flash-A-hybrid.sh`
   (pristine `fa904a75…`; device copy also at `/root/backup/dtbo-p10-orig.img`).
4. Confirm console + touch (3 nodes) + `tune2fs -l` error count vs 7-mount baseline.

Reassessment after rollback (§6): the adaptor-via-ethdr route is DEAD unless vdosys1
power exists — ethdr hardware is unpowered without its domain, and enabling the
driver only moves the failure from probe (-110, safe) to kms (freeze, unsafe). The
remaining options are all kernel-side: (a) create the vdosys1 power domain (extend
patch 0021 deliberately — understand first why vdosys1 was skipped: its clocks may
never bind, same as vdec); (b) keep ethdr dead and break the
`mtk_drm_get_all_drm_priv` rendezvous instead (vdosys0-only card — needs to confirm
the DSI main path never touches vdosys1 hardware; the ovl IRQ-disable + LARB -110s
say the display is only half-alive even on vdosys0); (c) leave the card parked and
work the touch-events + bias-IC items. p26 will need `twrp-fsck-p26.sh --state` from
TWRP after two power-holds in one night.

## 6. UPDATE 2026-09-15 ~02:10 — rolled back, console confirmed, touch down

Power-hold → bootloader → `PART=dtbo IMG=docs/lab/undo-kit/dtbo.img` rc=0 →
`fastboot reboot` → gadget t=27s, handoff + console in normal time (rc=0). The
401a42fa hang is confirmed trigger-specific (pristine boots fine), not a broken
device. Live state: ethdr single `mt8188` compat (pristine ✓), **touch 0 nodes**
(expected — rollback also removed the attempt-3 touch fixes), p26 mount count 13/37
with no error counter shown by this tune2fs (only `state: not clean`, normal while
mounted; `--state` from TWRP reads it properly if needed).

NEXT: re-flash recorded-good `docs/lab/dtb/work/p10-touch3.img` (`414dbdeb…`,
booted fine twice) to restore the touch baseline, then pursue §6 kernel-side — no
more display-DT flashes tonight.

## 7. UPDATE 2026-09-15 ~02:20 — touch baseline restored, night closed

`PART=dtbo IMG=docs/lab/dtb/work/p10-touch3.img` rc=0 → gadget t=27s. Script said
rc=3 (handoff grep missed the banner — passive reads, timing flake), but active
`send` proves the box healthy: shell answers, **touch 3 nodes**, p26 mounted.
(Rule of thumb earned tonight: rc=3 means "reads missed it" until a `send` says
otherwise; the 401a42fa rc=3 was real only because sends stayed dead 10 min.)

Final state: p20 kernel A, p10 attempt 3 (`414dbdeb…`, touch working), p26 rootfs,
boot `drm=0`, no card. The two `p10-disp.img` builds (`2d0b2630…`, `401a42fa…`) and
`docs/lab/mk-p10-disp-dt.sh` are kept for the record; do NOT reflash 401a42fa (boot
freeze) — and 2d0b2630 is obsolete (ethdr -110). Next session: §6 kernel-side
(vdosys1 domain analysis is offline-safe; any new p20/enablement test needs a fresh
risk call).

## 1. Device state at handover

Tablet ON, Arch+Omarchy rootfs (p26) on `/dev/ttyACM0` (gadget `0525:a4a7`).
Deliberately left loaded: `panel_pwr_nt36523b` with **`drm=1`** (attached to all three
DSI devices, rc=0, no oops) from the §3 test. Boot config untouched (`drm=0` via
`/etc/modprobe.d/panel_pwr.conf` + late rebind unit), so the next boot is the proven
touch-safe path regardless. p20 (kernel A) untouched; p10 still attempt 3
(`414dbdebc3453236`); p26 repaired earlier, `Mount count: 7/37`.

## 2. Re-diagnosis: the card is gated on vdosys1, not on merge compatibles

§5h.4's "DT compatible mismatch" describes STOCK mainline, but kernel A already
retargets the display tables `mt8195-*` → `mt8188-*` by same-length binary swap
(`linux/mkboot-A-patched.sh`, group "disp"). Live proof the swap works: the adaptor
logs `Failed to get id. type: 2, alias: 0/5` — type 2 = MERGE **resolved**, failing
only at the alias lookup (`comp_matches` covers MERGE alias 1–4; vendor DT has
merge0/merge5). A dtbo compat-only fix changes nothing there.

The real chain, all read off the running device + this tree's source:

* `mediatek-drm.3.auto` (vdosys0) matches 7 nodes (ovl/rdma/color/ccorr/aal/gamma/dsi0),
  all driver-bound. Its `mtk_drm_bind` returns **0 early** at
  `if (!mtk_drm_get_all_drm_priv(dev))` (`mtk_drm_drv.c:641`, `mmsys_dev_num=2`) —
  no card, no error, by design. It waits for vdosys1.
* `mediatek-drm.5.auto` (vdosys1) matches 2 (adaptor + merge5), both `(unknown) not
  registered` (`/sys/kernel/debug/device_component/mediatek-drm.5.auto`). Its ext path
  (`mt8195_vdosys1_driver_data`: OVL_ADAPTOR → MERGE5 → DP_INTF1) needs the adaptor.
* `mediatek-disp-ovl-adaptor.6.auto` probe fails: `No match device` — zero claimable
  children (merge alias miss; **ethdr has no driver and no alias**; padding/vdo1-rdma
  nodes don't exist, vendor folds them into `disp_pseudo_ovl0`).
* Deadlock: card needs both masters; vdosys1 needs the adaptor; the adaptor needs one
  child it can claim. (`device_component` "bound" on .3.auto with components "not
  bound" is this driver's normal steady state — its bind never calls
  `component_bind_all`; do not misread it as a completed bind.)

`drm=1` re-test this session confirms the vdosys0 half is complete: attach rc=0 on
all three DSI devices, `component_add` reached (no error), still no card and no bind
logs — exactly the early-return signature, not a missing DSI component. The
master rebind experiment (`unbind`/`bind` of `mediatek-drm.3.auto`) re-added the same
7 matches and stayed cardless, as predicted.

## 3. Fix: give the adaptor one claimable child (dtbo-only, no kernel rebuild)

`docs/lab/mk-p10-disp-dt.sh` (copy of the touch builder, touch half forced to
attempt-3 values) appends fragments 114–117 to entries 2+3 from pristine
(`fa904a75…`, sha-guarded):

* 114/115: `merge0`/`merge5` dual compatible
  `mediatek,mt8195-disp-merge, mediatek,mt8188-disp-merge` (harmless under kernel A,
  required by stock tables);
* 116: `disp_ethdr@1c114000` dual compatible `...-ethdr` (ethdr driver table wants
  `mt8195-disp-ethdr`; its probe is lenient — optional clocks/IRQ/resets);
* 117: `/aliases/ethdr0 = "/disp_ethdr@1c114000"` (adaptor stem for ETHDR is `ethdr`,
  `comp_matches` has ETHDR0 alias 0 → exactly one match → adaptor probes).

All `target-path` (no new `__fixups__` symbols — asserted). Output
`docs/lab/dtb/work/p10-disp.img` sha256
`2d0b26304eaa749fbd815ceaae0c5f5d4514bf24ec284e86cef82566cfff34d8`
(+879 B/entry, AVB blob preserved, 1,064 B slack). Touch half verified identical to
attempt 3 (node contents + fixups + blob payloads; the touch builder and its images
are untouched). If fragment 117 fails to apply in LK, worst case is today's behaviour
(adaptor still childless, touch intact — separate fragments); rollback is
`PART=dtbo IMG=$PWD/docs/lab/undo-kit/dtbo.img bash docs/lab/flash-A-hybrid.sh`.

Expected chain after flash + `drm=1`: ethdr binds → adaptor claims ethdr0 → adaptor
registers → .5.auto completes (adaptor + merge5) → vdosys1 binds → last master runs
`mtk_drm_kms_init` → card. Then the panel `prepare` (349 kd_hsd writes) runs for the
first time — expect it slow but accepted (previously ~0.5 s/write rejected with the
pipeline down).

## 4. RESUME ORDER (needs the operator: flash requires physical buttons)

1. Reach fastboot: power-hold → Vol-Down+Power → Recovery → "reboot to bootloader".
   (Never `reboot` from the shell — §5h.5 shutdown hang still applies.)
2. `PART=dtbo IMG=$PWD/docs/lab/dtb/work/p10-disp.img bash docs/lab/flash-A-hybrid.sh`
   — it will report HANDOFF rc=4 (its handoff grep is p24/p26-rootfs oriented; the
   dtbo flash + `fastboot reboot` + gadget-up + console-answer is what matters; the
   console takes ~80–120 s). Confirm `INROOT`-style manually with
   `python3 docs/lab/acm.py send 'df'`.
3. Verify live tree (all bounded, one reader at a time):
   `cat /proc/device-tree/disp_ethdr@1c114000/compatible | od -c` (dual, mt8195 first),
   `cat /proc/device-tree/aliases/ethdr0` (`/disp_ethdr@1c114000`),
   touch still 3 nodes (`grep -c '^N: Name="hid-over-i2c' /proc/bus/input/devices`).
4. `ls /sys/bus/platform/drivers/mediatek-disp-ethdr/` (want `1c114000.disp_ethdr`),
   `dmesg | grep ovl-adaptor` (want a claimed child, no `No match device`),
   `cat /sys/kernel/debug/device_component/mediatek-drm.5.auto` (want registered).
5. `rmmod panel_pwr_nt36523b; insmod /lib/modules/7.2.3-dirty/extra/panel_pwr_nt36523b.ko drm=1`
   then `ls /sys/class/drm/ /dev/dri/`. Card → read `mtk_drm_kms_init`/`prepare` log.
6. If no card: the new evidence is in `device_component` + adaptor dmesg — read those
   before any new DT guess (padding/rdma absence is the known next suspect; adding
   nodes for them is NOT a small overlay edit).
