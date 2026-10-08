# CHECKPOINT — 2026-09-19 — columns proven rotation-relevant, touch on vendor framing, fastboot blocked

**Resume here.** Supersedes `CHECKPOINT-20260918-labwc-desktop.md` for *display state*
(touch notes in `CHECKPOINT-20260918-touch-channel.md` still stand, plus §2 below).
Device healthy as left: p20 Arch on `/dev/ttyACM0` (`0525:a4a7`), portrait bars
held by modetest (`36:1200x2000`, rootfs panel module `drm=1 seq=1 vdo_mode=6
fmt=0`), touch enumerated (`event0-2`). Do **not** `reboot`/`poweroff` from the shell.

## 0. State in one line

Framebuffer proven pixel-perfect twice (`grim` screenshots fetched); glass shows
structured columns on portrait streams and goes dark on anything else tried.
Content is **rotated on glass** (foot titlebar points right) while MADCTL `0x00`
changes nothing. Touch moved to the vendor's real channel (HID feature `0x0b`)
with exact framing replicated, but the flash-ID read still needs constants only
a running vendor stack can reveal — and fastboot/TWRP is unreachable from here.

## 1. Jev/System One — live triages this session (`jev-1.13.0`, ~620ms/req)

Re-ran the three existing triages plus one new `docs/lab/jev_path_forward.py`
(created tonight, kept in tree):

| script | result |
|---|---|
| `jev_picture_triage.py` | `content_probe 0.78` — retired: labwc paints, columns remain |
| `jev_touch_triage.py` | `load_proxy 0.97` — retired: proxy loads, CTP enumerates |
| `jev_gpu_triage.py` | `build_mali_overlay 0.93` — stale: pixman bypasses GPU |
| `jev_path_forward.py` (new) | `touch_fw_state 0.68` over `display_columns 0.26`; `persist_units_unsafe 0.86`, `gpu_is_not_next 0.79` |

Path followed: touch first, then display per user pick (§3 of session).

## 2. Touch — vendor channel decoded, framed module built, flash ID still open

From objdump of `work-super/mods/i2c-hid-nt36523n.ko`:

- All vendor CTP traffic goes through HID feature report **`0x0b`**
  (`CTP_I2C_WRITE` 0x3af4 builds `[0b, len, ctx..., payload]` → SET_FEATURE;
  `CTP_I2C_READ` 0x394c does SET then GET `0x0b`). All prior sweeps into
  feature `0x02` / raw I2C never had a chance.
- `nvt_change_mode` (0x5890): `{50 mode}` + `{51 BB}` iff mode==0. Both sent
  via `0x0b`, accepted, live taps still `mt-eint` 11133→11133. Verified
  negative on the right channel.
- `nvt_check_fw_reset_state` (0x4480): 101 retries, passes iff reply byte1 ∈
  [expected, `0xaf`]. Ours is `0xf0` across power cycles → vendor's own check
  would fail: controller not app-ready.
- Register bytes come from runtime context word (+448), not the caller buffer
  — raw `{00 60}` worked by overlap; `{00 05}`/`{00 06}` fall through to
  descriptor bytes.
- `Read_Flash_MID_DID_GCM` (0x7f94) sends `0x9F` via `nvt_gcm_xfer` (0x79a4,
  chunked 256B). Flash table extracted from `.rodata`: MIDs
  `85/C8/C2/EF` + terminator — ready to interpret an RDID.
- `NT36523N_memory_map` (49 LE addresses) extracted; 37-candidate `vdev`
  sweep: 33× mailbox-default, 3× `ff`-NAK, 0 oracle. Slots are parsed but are
  not map addresses; blind iteration stopped as inefficient.
- **Module**: `sunstone_ctp_cmd` extended with `vctx`/`vdev0-2`/`vread_len`/
  `vwrite` (exact framed SET) / `vread` (framed SET+GET, reply kept whole);
  fixed an off-by-one in the length byte (`[1]` = m+5). Builds clean, deployed,
  verified on device. Stale comment about raw `{0x60,0x00}` corrected.
- Next for touch: flash MID/DID needs the READ constants from a running vendor
  stack (TWRP+i2c trace) — blocked, see §4.

## 3. Display — columns characterized, rotation proven, transport narrowed

- `grim` screenshots (fetched `/tmp/shot.png`, `/tmp/shot2.png`, `/tmp/shot3.png`):
  compositor output flawless every time. Fault is strictly DSI-output→glass.
- `seq=0` (kd_hsd) + content = dark + horizontal lines; `seq=1` (tg_inx) +
  content = six columns + readable terminal. **Glass is INX.**
- Glass photo of modetest bars (landscape tablet): full bar set on left ~2/3,
  shifted/echo blocks on right third, fine vertical lines throughout.
- Text oracle: foot `ORACLE-UPRIGHT-ABCDEF-123456` TXT upright in fb appears
  with **titlebar pointing right on glass** → panel scans rotated vs fb.
  MADCTL `0x00` (new `madctl` live knob, exact framing) → no change.
- `fmt` sweep: RGB888→3 cols, RGB666P→4, RGB565→3 (stride model killed).
  `lanes=2` → dead link (4 required, closed).
- `vdo_mode` 0/1/2/3/6 + PLL ±6%: identical (unchanged).
- DCS tail (`dcs_tail`, new param): `3A 77` + `2A/2B` full-window, then full
  tail with `ff 10/fb 01` page prefix + MADCTL — accepted (`-> 0`) but no
  visual change; one full-tail load blanked (page-register side-effect risk
  noted, recovered by reload with `dcs_tail=0`).
- 2000x1200 stream attempt: CRTC genuinely active (`fb 63`, verified in
  debugfs state) but glass dark/flicker; sane porch (hsync=8) same. Parked.
- Docs found: mainline `panel-novatek-nt36523.c` (j606f 1200x2000 BOE,
  `lanes=4 RGB888 VIDEO|BURST|NON_CONT|LPM`, porch 58/2/60 + 26/2/93) is the
  sibling reference; its init uses `set_pixel_format` inside MFR pages.
  Collabora 6.13 article: already in our 7.2.3 tree; OF-graph note validates
  the DT-path approach. ARM Mali-G57 page 403s and is the wrong layer anyway.
- Vendor DT check: single DSI (panel@2 on disp_dsi0, SKU siblings .0/.3),
  no `data-lanes` override, no DSC strings in vendor panel.ko, no DSC in our
  config (both sides uncompressed — DSC theory dead).

## 4. Hard blocks discovered (do not retry blindly)

- **rmmod after a broken modeset oopses mainline `mtk_crtc_destroy`**
  (NULL deref, module stuck at -1, card gone) — power-cycle is the only
  recovery. Valid-modeset reloads remain safe (10+ clean ones). Rule: never
  rmmod with a failed modeset outstanding; kill all DRM clients first.
- **Fastboot unreachable from here**: BCB `bootloader` written+verified but
  kaeru ignores it (still present after boot); TOPRGU WDT is disarmed in HW
  (3+ min with pet thread frozen via cpu1-offline + core magic-closed, no
  fire); no adbd; keys give recovery-only (p21 = mainline image, TWRP long
  overwritten); 48MB transfers too slow for device-side flashing.
- **TWRP cycle blocked** on the above. Its 5 ground truths stay queued: live
  DCS reads, traced vendor init (delays + missed writes), real mode timing,
  DSI state, touch HID constants.
- p21 currently holds a mainline initramfs image (no proxy modules, no Arch).
  p20/p26 untouched. BCB re-cleared to zeros after the attempt.
- p26 ext4 error count 61 → 64+ across tonight's power-holds. Watch; fsck
  from TWRP if it climbs fast.

## 5. Queued next (in cost order)

1. MADCTL sweep (`0x20/40/60/80/A0/C0`) vs portrait bars — knob is live,
   module needs redeploy after every reboot (`/tmp` is RAM). ~3 min each.
2. j606f porch移植 (58/2/60 + 26/2/93) as a mode alt — 2-line edit.
3. Vendor `ext_*_params` full parse (host-only) for lanes/rate/format truth.
4. Touch flash-ID via TWRP trace if fastboot ever becomes reachable.
5. `wlan0` (CFG80211 rebuild + p20 flash), GPU (2-vs-3 PD diff) — still parked.

## 6. Resume order (this boot)

Console on `/dev/ttyACM0` via `python3 docs/lab/acm.py send '<cmd>'`.
Display (boot `drm=0`): `modprobe sunstone_drm_gate` →
`rmmod panel_pwr_nt36523b` → `modprobe panel_pwr_nt36523b drm=1 seq=1
vdo_mode=6` → `seatd` → `WLR_RENDERER=pixman WLR_BACKENDS=drm
WLR_NO_HARDWARE_CURSORS=1 labwc -s foot` (needs `/tmp/xdg` mkdir on fresh
boot). Workspace panel module must be redeployed from host after any reboot
before `lanes`/`dcs_tail`/`madctl` knobs exist. Touch needs no action
(enumerates at boot). Never `reboot` from shell; power-hold + normal power-on.
