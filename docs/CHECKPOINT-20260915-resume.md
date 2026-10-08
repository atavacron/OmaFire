# CHECKPOINT — 2026-09-15 ~02:25 (session close; RESUME HERE)

Supersedes `CHECKPOINT-20260915-disp-dtbo.md` (§0–§7 there stay the detailed log;
this file is the resume sheet). Prior: `CHECKPOINT-20260914-touch-attempt3.md`
(touch + panel-driver bring-up, still valid for those halves).

## 0. State in one line

Tablet ON, Arch+Omarchy (p26) on `/dev/ttyACM0` (`0525:a4a7`), **touch working
(3 HID nodes)**, boot `drm=0`, **no DRM card**. p10 = attempt 3 (`414dbdeb…`).
Device healthy; night's flashing done (4 button cycles); nothing pending on hardware.

## 1. Slots and images

| slot | content | sha (first 16) | note |
|---|---|---|---|
| p20 boot | kernel A `boot-A-patched.img` | (unchanged) | binary-swapped display tables `mt8195-*`→`mt8188-*`; one-step rollback, never touched |
| p21 recovery | TWRP | — | not re-verified this session |
| p22 vendor_boot | pristine | `01b3daa945e75e3d…` | untouched |
| p10 dtbo | **attempt 3 touch** | `414dbdebc3453236` | `docs/lab/dtb/work/p10-touch3.img`; touch needs this — pristine kills touch |
| p26 userdata | Arch+Omarchy ext4 | mount 13/37, no error counter shown | 2 power-holds tonight; run `twrp-fsck-p26.sh --state` from TWRP if errors appear |
| p3/p4/p5/p25 | never touched | — | Fire OS restorable (undo kit + `restore-fireos.sh`) |

Recorded images in `docs/lab/dtb/work/`: `p10-touch3.img` `414dbdeb…` (GOOD, in
device); `p10-disp.img` builds: `2d0b2630…` (obsolete) and **`401a42fa…` (DO NOT
FLASH — freezes boot pre-handoff, proven, rolled back)**. Pristine p10
`fa904a75…` in `docs/lab/undo-kit/dtbo.img` (+ device `/root/backup/dtbo-p10-orig.img`).

## 2. Done (this session)

* Re-diagnosed the card gate on live evidence (old "merge compat mismatch" theory was
  stale — kernel A already swaps those strings; adaptor log `type: 2` proves it).
* `drm=1` load test: attach rc=0 all three DSI devices, no oops, no card — vdosys0
  half complete. Master unbind/bind re-probe: same 7 matches, no bind.
* Built `docs/lab/mk-p10-disp-dt.sh` (touch builder untouched): attempt-3 touch +
  fragments 114–117 (merge dual-compat, ethdr dual-compat, `/aliases/ethdr0`).
* Flashed 2d0b: overlay applied (dual compatibles + alias live, touch intact) but
  ethdr probe fails **-110** — its `power-domains` names VDOSYS1, which does not
  exist (`pm_genpd_summary`: vdosys0 on, no vdosys1; scpsys patch 0021 skips non-MFG
  subdomains). `clk-mt8188-vdo1` is bound, so clocks are plausibly fine.
* Tried empty `power-domains;` (401a42fa): dtc silently drops `/delete-property/`
  in detached overlays (measured, rc=0 — new hazard entry), empty property survives.
  **Result: boot freeze** (gadget t=27s, zero console 10 min, banner never printed →
  kernel-stage). Enabling ethdr moves failure probe→kms (safe→unsafe). Rolled back
  to pristine (rc=0, normal boot — trigger-specific, device fine), then restored
  touch3 (rc=0 flash; script rc=3 was a passive-read flake, active `send` healthy).

## 3. The gate, precisely (causal chain)

1. `.3.auto` (vdosys0) matches 7 (ovl/rdma/color/ccorr/aal/gamma/dsi0), all bound;
   `mtk_drm_bind` returns 0 early at `!mtk_drm_get_all_drm_priv` (`mmsys_dev_num=2`).
   (`device_component` "bound master / unbound components" is this driver's normal
   steady state — it never calls `component_bind_all`. Do not misread.)
2. `.5.auto` (vdosys1) matches 2 (adaptor + merge5), both `(unknown) not registered`
   (loop breaks at index 0 while adaptor missing — merge5 never even looked up).
3. Adaptor `.6.auto`: merge0/5 → type MERGE, alias 0/5 ∉ comp_matches (1–4 only) →
   skip; ethdr → no device (-110); padding/rdma nodes absent (folded into
   vendor `disp_pseudo_ovl0`). Probe defers forever; post-timeout nothing retriggers.
4. Merge5's own component IS registered (merge driver bound, `component_add` in
   probe) — it attaches the moment index 0 (adaptor) resolves.

## 4. Resume order (all kernel-side; no DT flashes planned)

1. (Offline) Why is there no vdosys1 domain — extend patch 0021 deliberately?
   Read why the skipped subdomain's clocks never bind; check whether vdosys1 shares
   that fate. If the domain can exist, ethdr powers and the adaptor route reopens
   (still needs a careful, non-freezing kms test — `drm=1` manual load first).
2. (Offline) vdosys0-only card: break the `mtk_drm_get_all_drm_priv` rendezvous
   (kernel rebuild + p20 flash — big hammer). Precondition to verify in source:
   the DSI main path never touches vdosys1 hardware. Weigh against LARB -110s +
   the ovl IRQ-disable — display is half-alive even on vdosys0.
3. (No kernel) Park the card: physical touch-events test (2 min, last unproven touch
   link), TPS65132 bias NACK (only matters if picture looks wrong later).
4. If p26 errors ever climb: `docs/lab/twrp-fsck-p26.sh` from TWRP (needs buttons).

## 5. Guardrails (binding, re-learned tonight)

* **Never `reboot` from the shell** (shutdown hang, gadget-up/console-dead). Power-cycle
  or TWRP `adb reboot`. Flashing needs fastboot via Recovery → "reboot to bootloader".
* Console: `python3 docs/lab/acm.py send '<cmd>' <timeout>` only; bounded, one reader.
  Flash-script rc=3 means "passive reads missed the banner" until an active `send`
  says otherwise (both outcomes seen tonight).
* dtbo builders must fail loudly; dtc drops `/delete-property/` and unresolvable
  `&symbol` (rc=0) — assert the surviving form, never the intent.
* Never write p3/p4/p5/lk/preloader; never rootfs into p25; device writes via
  fastboot/TWRP only. Do NOT flash `401a42fa…` (freeze) or any SHA on the §0 list.
* Boot stays `drm=0` (`/etc/modprobe.d/panel_pwr.conf` + late rebind unit); `drm=1`
  is manual-load only. Verifier `/tmp/hermes-verify-panel-driver.sh` dies with /tmp —
  re-create from §7 of the 20260914 file (55 checks, two reload cycles).
