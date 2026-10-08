# CHECKPOINT — 2026-09-20 — **RESUME HERE** (tablet charging after a battery brown-out)

Supersedes `docs/CHECKPOINT-20260920-display-orientation.md` as the resume point; that file keeps the
display evidence in full. Nothing here is speculation — each claim is tagged with where it came from.

## 0. One-paragraph state

The tablet **ran out of battery at 2026-09-20 03:43 UTC** while running our Linux (labwc+foot desktop
on the glass). It is off. `/dev/ttyACM0` is gone and **nothing of ours enumerates on the USB bus**.
Its eMMC was not touched — Fire OS and the `p10`/`p20` partitions are intact, no flash was attempted,
and the console **comes back by itself** on the next boot (§2). The display question is *answered*
(§4); touch is still walled (§5); and this outage exposed a real gap: **our bring-up has no power or
battery awareness at all** (§6).

## 1. What happened (evidence)

Host kernel log, no device-side access needed:

```
23:43:10 usb 3-3: USB disconnect, device number 87          <- our ACM gadget
23:43:15 usb 3-3: new high-speed USB device number 88
23:43:15 usb 3-3: New USB device found, idVendor=0e8d, idProduct=2000, bcdDevice=1.00
23:43:15 usb 3-3: Product: MT65xx Preloader / Manufacturer: MediaTek
23:43:15 cdc_acm 3-3:1.0: ttyACM0: USB ACM device
23:43:17 usb 3-3: USB disconnect, device number 88          <- gone 2 s later, nothing since
```

`0e8d:2000 MT65xx Preloader` is the SoC **BootROM** identity: the tablet tried to start on
insufficient current and browned out. Combined with the user's report (portrait desktop, a window with
horizontal black/white lines, a cursor in the upper-left — i.e. the `labwc -s foot` session left
running, scanning fb 63), the tablet was working normally until power failed. This was **not** a
kernel panic, hang or brick: no panic evidence exists, and the USB identity shown was the preloader,
not a live kernel.

## 2. Resume procedure (ordered — do these in this order)

1. **Charge it on the stock charger** (or a USB-C hub with PD passthrough). The host's USB port cannot
   sustain our debug desktop and is exactly what drained it — see §6.
2. When it powers up, **plug it into the host's USB** (data) and boot. The ACM gadget is created by
   our own initramfs (`linux/initramfs/init`: configfs `g1` + `acm.usb0` + a getty on `/dev/ttyGS0`),
   so **`/dev/ttyACM0` reappears ~15 s into the boot by itself** — nobody has to type anything on the
   tablet.
3. Watch for it and capture the post-outage state read-only:
   `bash docs/lab/reconnect-watch.sh 90` → writes `docs/lab/reconnect-<stamp>.log` (uptime, `dmesg`
   head, power supplies, our modules, DRM + input). It sends nothing that changes device state.
4. From that log, check first: (a) `dmesg | head` for the unclean-shutdown **ext4/fsck** lines (the
   `p26 ext4 error count` item), (b) `/sys/class/power_supply/` — **expected empty** (§6),
   (c) `lsmod` + module params vs. the last known-good below.
5. Re-establish the known-good state (see §3) and confirm the scanout before trusting anything else.

## 3. Known-good bring-up (as verified on 2026-09-20)

* **Panel module** — workspace build, **`sha256 731ce729…`**, `srcversion 5F9B9AF7…`, loaded from
  `/tmp/panel_pwr_nt36523b.ko` with `drm=1 seq=1 vdo_mode=0 dcs_tail=1` and `madctl=-1` (no MADCTL
  write). `/lib/modules` holds an **older** build — re-deploy with `docs/lab/deploy-module.sh`
  (`NO_LOAD=1` to stage only) and `insmod` with those params. `/tmp` is tmpfs, so **the module is gone
  after every reboot**.
* **DRM** — the panel module load creates the DRM device, and **its index shifts** (`card0` → `card1` /
  `dri/1` after reloads). Never hardcode `card0`/`dri/0`; resolve the mediatek node by driver name
  (`/sys/kernel/debug/dri/*/name`), which `docs/lab/drm_*.py` now do.
* **Needs a modeset to light** — the module load alone leaves the CRTC off: `modetest -s 36:1200x2000`
  (`XDG_RUNTIME_DIR=/tmp/xdg`). No client holding a mode ⇒ no scanout (`fb0/blank=4`).
* **Desktop** — `seatd` then
  `XDG_RUNTIME_DIR=/tmp/xdg LIBSEAT_BACKEND=seatd WLR_RENDERER=pixman WLR_BACKENDS=drm,libinput WLR_NO_HARDWARE_CURSORS=1 nohup labwc -s foot`
  (Hyprland cannot GLES on this device).
* **Prove it is live** — `plane[37] → crtc=crtc-0, fb=<N>, allocated by = labwc` and `crtc[61] enable=1`
  in the debugfs state; `drm_fbdump.py <N> 300` reads the compositor's own pixels back.
* **Oracles** — `drm_fbarrow.py [auto|fb]` (arrow + F), `drm_fbpaint.py` (bands 1..9,0), `drm_fbdump.py`
  (readback). Paint into a **non-scanned** fb when you must not disturb the glass.

## 4. Display: the question is answered (do not re-litigate)

Verified with an orientation-unambiguous arrow oracle, with the hold specified:

* **The scanout is correct — it is not rotated.** In portrait hold the arrow points UP. The panel is
  **portrait-native 1200×2000**, exactly like our mode and framebuffer. Earlier "rotated 90°" reports
  were the *landscape hold* (this device is naturally held landscape, so a portrait framebuffer looks
  sideways in the hand).
* **Dead route:** the panel **ignores MADCTL scan-direction bits entirely** — `0x00` *and* `0x20` (MV,
  row/column exchange) written in the standard page both leave the picture unchanged. A transposed
  (landscape-native) framebuffer is therefore impossible. Do not re-run this.
* **Dead route:** the DRM plane's `rotation` property is `rotate-0 rotate-180 reflect-x reflect-y` —
  **no 90°/270°**. Plane-level rotation cannot give a landscape desktop.
* **Fixed en route:** `madctl` never actually reached MADCTL — it wrote `0x36` *after* the tail switched
  to the vendor page (`ff 10` → `fb 01`). New module param **`madctl_where`** (0=vendor page, old
  behaviour; 1=standard page, before the switch; 2=after an `ff 00` reset) makes the knob real, and the
  dmesg ordering for both branches is verified.
* **The only remaining route to a landscape desktop** is a **software rotation on the compositor side**
  (panel orientation → wlroots transform; labwc has no transform knob of its own, and the mediatek path
  does not propagate `drm_panel` orientation to the connector — nothing in `mediatek/` or `bridge/`
  calls `drm_connector_set_panel_orientation`). Two candidates, in cost order:
  1. our **panel module** calls `drm_connector_set_panel_orientation()` for the connector (exported;
     creates/attaches the property on demand). Deployable over the console — no flash. Needs a
     compositor restart to be picked up.
  2. push an **aarch64 `wlr-randr`** (host fetches the Arch-ARM package, we push the binary) and set
     the transform per output. The device has no network; the host does.
  Until then the honest configuration is a **portrait desktop** (hold the tablet tall).

## 5. Touch (unchanged, still walled)

Controller enumerates (`/dev/input/event0-2`, HID node `0018:0603:6E0C.0001`) and **emits nothing**:
`hid-over-i2c` IRQ frozen over 25 s, 0 events. The framing defect is real but is **not** the blocker —
mainline would drop its reports anyway (`i2c-hid-core.c:561`, descriptor 79 vs device 768). Next
experiment when there is appetite: add `{0x0603, 0x6E0C, I2C_HID_QUIRK_BAD_INPUT_SIZE}` to
`i2c_hid_quirks[]` and rebuild `i2c-hid.ko` — **unverifiable until the controller reports**, so do not
claim it as fixed before then. The open question remains the firmware/`app_ready` wall.

## 6. NEW GAP — the device has no power awareness (why this outage happened)

* `build/.config` has **`CONFIG_CHARGER_MT6360=m`** (`MFD_MT6360=y`), but
  `arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dts` has **no charger/battery/gauge node** (it
  only `#include`s `mt6359.dtsi`). So there is no fuel gauge and **expected no `/sys/class/power_supply`**
  — the kernel cannot report %, current or charger state. Confirm on reconnect; if empty, that is the
  explanation, not a regression.
* **Failure mode:** on host USB the tablet is a USB peripheral drawing a host-port's worth of current
  while running a **pixman software-rendered desktop with a lit panel**. That is a large deficit — it
  drains steadily and browns out mid-session (as it just did). It also means **a long unattended
  desktop session is a way to lose the session.**
* **Mitigations now:** charge from the stock charger or a **PD-capable USB-C hub** while keeping data;
  **dim the backlight** (LP8556 behind our module) and **stop the `labwc` session when not actively
  watching the glass**; keep sessions short; if Fire OS is bootable it will show the true percentage.
* **Parked work item:** add the MT6360 charger (+ gauge, if any mainline driver fits) DT node so the
  device can report charge state and we can warn before it dies. A DT change means a `p20` boot-image
  rebuild **and a flash — currently blocked** (fastboot/TWRP unreachable), so this is parked behind that.

## 7. Session artifacts and their verification

* **Changed:** `linux/sunstone-mods/panel_pwr_nt36523b/panel_pwr_nt36523b.c` (`madctl_where` +
  `panel_tail_madctl()`; built clean, deployed, dmesg-verified on hardware);
  `docs/lab/drm_fbarrow.py` (new `auto` fb detection + mediatek-node resolver),
  `docs/lab/drm_fbpaint.py`, `docs/lab/drm_fbdump.py` (resolver).
* **Added:** `docs/lab/reconnect-watch.sh` (§2 step 3);
  `docs/lab/reference-omarchy-mac-review.md` (what to borrow from `omacom/omarchy-mac`);
  this file.
* **Verification (ad-hoc, device-side, sentinel-based — this tree has no suite): 5/5 then 6/6.**
  Module: builds; device `.ko` == host build; `madctl_where` exposed; `where=1` writes MADCTL *before*
  `page ff 10`; **regression** `where=0` still writes it *after* `page fb 01`. Tools: mediatek node
  resolved (`dri/1`); `drm_fbdump.py` read the compositor's live fb 63 back; `drm_fbarrow.py` painted
  fb 62; `drm_fbpaint.py`'s write read back `LANDED`; **live scanout untouched** (`plane[37] fb`
  stayed 63).
* **Tool gotchas learned the hard way:** the **DRM card index shifts after panel-module reloads**
  (resolve by driver name); the console **wedges on any command with unbalanced quotes** —
  `python3 docs/lab/acm.py ctrlc` unwedges it (a queued command then executes); **`grim` can hang**
  (needed a `^C`); `pgrep -c labwc` can count a **zombie** and lie — check `pgrep -a`; killing `labwc`
  can leave the seatd session stale, so restart `seatd` before relaunching the compositor.

## 8. Guardrails (unchanged, plus one new)

* **Never `reboot` from the shell** (three times it hung the shutdown: getty stopped, gadget still up).
* **Never `rmmod` the panel module with a failed modeset outstanding** — kill DRM clients first.
* Keep the **vendor `tg_inx` timing** (1240/1248/1276 @168432); `vdo_mode=0` is the working value.
* **New:** do not leave the pixman desktop running unattended on host USB power (§6).
* Fastboot/TWRP unreachable ⇒ no DT/boot/rootfs changes are deployable; modules and console scripts are.

## 9. Parked items

`wlan0` · GPU power-domain count · boot-durable no-`rmmod` units (staged in `linux/rootfs`, **not
installed**; the old `sunstone-kiosk` unit stays **disabled** on p26 — it wedged the boot on
2026-09-18) · `p26` ext4 error count (check after this unclean shutdown) · **charger/gauge DT node**
(§6) · CTP firmware/`app_ready` wall (§5) · landscape desktop via compositor transform (§4).

## 10. Reference

`docs/lab/reference-omarchy-mac-review.md` — `omacom/omarchy-mac` (Asahi/ARM64 Omarchy) is worth
borrowing from for: the **"don't re-set the mode"** rule (a redundant DPMS-enable forces a modeset,
which re-runs our 339-write DCS tail and blanks the panel), polled **modeless-output recovery**, the
**per-hardware quirk script** framework, **assert-the-invariant / run-migrations-twice** testing
conventions, and the host-side route to **aarch64 binaries** (fetch on the host, push over ACM).
