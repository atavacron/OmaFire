# CHECKPOINT — 2026-09-27 — touch: the CTP was never dead. The descriptor is.

**Resume here.** One sentence: the NT36523N touch controller is healthy, app-ready and
streaming reports on every tap — the kernel never turns them into multitouch because the
controller's HID report descriptor is neither protocol A nor B, and this compositor
(Hyprland/aquamarine) silently drops every touch device libinput hands it. Touch now works
through the *pointer* path (taps and drags register, direction calibrated), but taps do not
land exactly under the finger because this libinput build has no way to disable pointer
acceleration. §7 is the concrete next step and it is one file.

Session context: the desktop work earlier the same day is in
`docs/CHECKPOINT-20260926-hyprland-on-gpu.md` (Hyprland rendering GLES 3.0 on the
Mali-G57 via aquamarine's render-node fallback, plus the boot-persistent session units).
This file is the touch thread and assumes that one has been read.

---

## 1. The firmware is fine — proved with the corrected vendor frame

`docs/CHECKPOINT-20260924-2233-ctp-readiness.md` had reconstructed the correct
reset-state frame but never run it, and the leading hypothesis was "the CTP never finishes
its firmware init". That hypothesis is **dead**. Rebuilt the corrected
`sunstone_ctp_cmd.ko` from the in-tree source (sha of source `10a142a0…`, the corrected
one; the in-tree `.ko` was the stale `26e1e8b9…`) in an isolated `M=` build:

```
artifact eaa8388ed357e86b8f005c7a47f2d136c17961de2984710745e98420e6845e33
vermagic 7.2.3-dirty SMP preempt mod_unload aarch64
```

which is **bit-identical to the artifact the 09-24 checkpoint recorded**, so the source in
the tree is the corrected one and the build is reproducible.

Loaded as `vctx=0x2fd00 vdev0=0xf8 vdev1=0xf4 vdev2=0x03 vread_len=6`, then one read:

```
SET_FEATURE 0x0b [0b 0b 00 f8 f4 03 60 fd 02 00 08 00]      (ctx = 0x0002fd60, as corrected)
GET 6 bytes [0b a3 0c 00 23 17]
```

`data[1] = 0xa3`, and the vendor predicate compares offset 1 against `[expected, 0xaf]` with
`expected ∈ {0xa0, 0xa1, 0xa3}`. **So the controller reports an accepted post-reset state.**
The old wrong-context call (`0x3f004`) returned `0b 3e 0c 00 00 01` — `0x3e` is in none of
those ranges, which is exactly why it was uninterpretable. The companion `0x51` firmware-pipe
read returns `0b 00`.

Then, with the operator tapping, on `/dev/input/event0`:

| | |
|---|---|
| reports in 120 s of tapping | **2 487** |
| CTP IRQ (`mt-eint`, hid-over-i2c) delta | **2 487** — one interrupt per report |
| reports in 20 s with nobody touching | **0**, IRQ flat |

So the controller is alive, app-ready, and silent when idle. Everything that looked like a
dead controller for a month was the *next* stage.

## 2. The actual wall: the report descriptor is neither protocol A nor B

HID has no "slot" usage. Multitouch works because the descriptor is one of two shapes:

* **protocol A** — one logical collection holding a **Contact Count** (Digitizer 0x26/0x09)
  followed by that many contact blocks, or
* **protocol B** — one logical collection **per slot**, each opening with a **Slot** usage
  (0x14).

`hid-multitouch` turns either into `ABS_MT_SLOT`. This controller ships **neither**:
report id 1 is ten+ identical `TipSwitch / ContactID(0x51) / X / Y / X / Width / Height`
blocks inside one application collection. Pulled the descriptor off the tablet
(`/sys/bus/hid/devices/0018:0603:6E0C.*/report_descriptor`, 1 722 bytes) and decoded it
with a new tool, `docs/lab/hid-rdesc.py`:

```
=== report id 1 ===
   Arr size=1  count=1   TouchScreen[-] TipSwitch[BTN_TOUCH]
   Arr size=7  count=1   ContactID[ABS_MT_TRACKING_ID]
   Arr size=12 count=1   X[ABS_X]
   ...  (the same seven fields, ten times)
   -> NEITHER Contact Count nor Slot usage -> usages map 1:1, NO ABS_MT_SLOT is ever emitted
```

Consequences, all confirmed on the wire:

* the kernel delivers `ABS_MT_TRACKING_ID`, `ABS_MT_POSITION_X/Y`, `ABS_MT_TOUCH_MAJOR/
  MINOR`, `ABS_MT_ORIENTATION`, `ABS_MT_PRESSURE`, plus `ABS_X/Y`, `ABS_PRESSURE` and
  `BTN_TOUCH` — and **never `ABS_MT_SLOT`**, in any capture;
* libinput identifies contacts **by slot**, so it produces nothing. This is the real reason
  every earlier capture looked dead while the kernel was being flooded.

Note: `ABS_MT_SLOT` being absent from the event stream is *not* by itself a bug — the input
core deliberately swallows `ABS_MT_SLOT` and re-emits it only when the slot *changes*
(`input_handle_abs_event()`), so a single-contact device legitimately never emits it. The
descriptor is the problem, not the missing event.

The coordinates need no scaling: the descriptor's Logical Maximums are **X 1200 / Y 2000**,
i.e. the panel's native portrait mode, and the report descriptor also carries the physical
size (133 × 222 mm).

## 3. The repair module — `linux/sunstone-mods/sunstone_mt_fix/`

A side-band `input_handler` on the CTP that republishes its reports on a second input
device. It never binds the i2c client and never claims the address; it holds the source
handle open by hand because `input_pass_values()` skips handles with `open == 0` and
nothing would ever open a side-band one (`input_open_device()` is exported).

It matches the CTP by **device name** (`hid-over-i2c 0603:6E0C`), not by USB id: all three
of this controller's HID nodes report `0603:6E0C`, and two of them are `… Stylus`. With
`grab=1` (default) it grabs the CTP so libinput sees one device instead of one working and
one permanently silent.

Publish modes (`mode=`, default 2):

| mode | shape | result |
|---|---|---|
| 0 | protocol B: `ABS_MT_SLOT` + tracking IDs | **correct, ignored.** libinput: "device is a touch device", nothing reaches the compositor |
| 1 | `BTN_TOUCH` + `ABS_X/Y`, no `ABS_MT_*` | **also ignored** |
| 2 | `REL_X/REL_Y` + `BTN_LEFT` (relative pointer) | **works** — taps and drags register |
| 3 | `ABS_X/ABS_Y` + `BTN_LEFT` (absolute "mouse") | cursor does not move: a mouse with no REL axes gives libinput nothing to position from |
| 4 | `INPUT_PROP_DIRECT` + `BTN_TOOL_PEN` + `ABS_X/Y` (tablet) | libinput **refuses** it — see §5 |

Plus `rot=` (default 3, see §4) and `cursor_x`/`cursor_y` (fed by a userspace daemon, §6).

## 4. Direction, measured

With the panel reporting in native portrait space and the display rotated (`transform = 1`,
a 2 000 × 1 200 logical frame), a *relative* pointer gets no transform from the compositor —
libinput only transforms absolute devices — so the deltas have to be rotated in the kernel.

Measured rather than assumed: one slow swipe of the physical left edge to the right edge,
summarised by `docs/lab/swipe-summary.py`:

```
dev  n     netREL_X  netREL_Y
event3 1174  -1509    -83
```

A physical horizontal swipe is a movement along the panel's native **Y** axis towards
*decreasing* Y. Emitted unchanged (rot 0) the pointer goes **up** the screen; rotated the
other way (rot 1) it goes **left**. `rot 3` maps it to `+X` — physical right — and the
operator confirmed *"cursor follows the finger"*. Default is 3, and `rot` is writable at
runtime (`echo 3 > /sys/module/sunstone_mt_fix/parameters/rot`).

## 5. Why the tablet/pen mode fails, and the lead that should fix it

Mode 4 is the *right* answer in principle (absolute position, no pointer acceleration), and
libinput got progressively closer before stopping:

```
event3 - sunstone-pen: is tagged by udev as: Tablet
ERR libinput bug: missing tablet capabilities: btn-stylus resolution. Ignoring this device.
   → after adding BTN_STYLUS/BTN_STYLUS2 + ABS_Z/RZ/RX/RY/THROTTLE:
ERR libinput bug: missing tablet capabilities: resolution. Ignoring this device.
   → udev ID_INPUT_WIDTH_MM=133 / ID_INPUT_HEIGHT_MM=222 (rule 70, after 60-input-id):
      no change.
```

The libinput documentation (tablet-debugging, "resolution indicates that the device does not
have a resolution set for the x and y axes. This can be fixed with a **hwdb entry**") and
the known systemd fix for virtual tablets both say the same thing: for a virtual device the
resolution has to be supplied through **hwdb**, because udev writes it back into the kernel
(`EVDEV_ABS_00`/`EVDEV_ABS_01`). The kernel-side `absinfo[ABS_X].resolution = 9000` that the
module sets is evidently not what this libinput reads.

Everything needed is already on the tablet: `/usr/bin/systemd-hwdb` exists and
`/etc/udev/hwdb.d/` is empty. The device's modalias is:

```
input:b0006v1209p0001e0001-e0,1,2,3,k110,r0,1,8,a0,1,18,2F,30,31,34,35,36,39,3A,mlsfw
```

(b0006 = BUS_VIRTUAL, v1209 = the pid.codes community VID the module uses, p0001). The
capability string `a0,1,18,2F,30,31,34,35,36,39,3A` lists the ABS codes: 0 (X), 1 (Y),
0x18 (Z), 0x2F (MT_SLOT), 0x30/0x31 (MT_POSITION_X/Y), 0x34 (MT_ORIENTATION), 0x36? and
0x39/0x3A (MT_TRACKING_ID/PRESSURE) — worth re-reading from a mode-4 load.

## 6. Why taps still do not land under the finger (the remaining flaw)

Mode 2 is a *relative* pointer, so the cursor is wherever accumulated motion left it. The
module re-bases it at the start of every gesture — `warp_to_touch()` emits the motion from
the compositor's reported cursor position to the touched point, immediately before the
deferred button press — and the position is fed in by
`linux/rootfs/usr/local/bin/sunstone-cursor-sync.sh`, which polls `hyprctl cursorpos` every
0.2 s into `cursor_x`/`cursor_y`. The warp demonstrably fires (`warp -51 21`, `warp 21 -30`,
`warp -13 4`, …).

It still misses, and the reason is now known: **libinput's pointer acceleration scales the
motion**, so a pixel-valued jump does not move the pointer by that many pixels. The obvious
lever does not exist here — this is libinput 1.28 (`libinput.so.10.13.0`) and it contains
**no `LIBINPUT_CONFIG_*` udev property strings at all**, only `ID_INPUT_*`. The
`ENV{LIBINPUT_CONFIG_ACCEL_PROFILE}="none"` in `70-sunstone-touch.rules` is therefore
inert; it is kept because it is correct and costs nothing, but do not expect it to do
anything on this libinput. Disabling the profile from outside the compositor is not possible
without a compositor-side API.

So the choice is: (a) accept mode 2's offset, (b) get the absolute/tablet path working via
hwdb (§5) and drop acceleration entirely, or (c) calibrate an empirical gain, which is
fragile because libinput's adaptive profile is speed-dependent.

## 7. Next action, in order

1. **hwdb the resolution and retry mode 4** — the highest-value step, and it is one file:
   ```bash
   # /etc/udev/hwdb.d/60-sunstone.hwdb   (push with docs/lab/push-file.sh)
   evdev:input:b0006v1209p0001*
    EVDEV_ABS_00=::9000
    EVDEV_ABS_01=::9000
   ```
   then `systemd-hwdb update && udevadm trigger --subsystem-match=input --action=add`, load
   with `SUNSTONE_MT_MODE=4 /usr/local/bin/sunstone-mt-fix.sh load`, restart the session and
   check the aquamarine log for the resolution complaint going away. 9 000 units/m is
   1200 units over 133 mm and 2000 over 222 mm, i.e. the panel's real size.
2. If the tablet is accepted: test taps, then add pressure/tilt passthrough (the report
   fields are known from the descriptor) and two-finger tracking.
3. If the tablet is still refused, mode 2 is a perfectly usable fallback and the honest
   remaining gap is the acceleration offset; a compositor-side `accel set flat` in
   aquamarine, or a wlroots/labwc session (which does handle touch properly), would close
   it. **labwc is the cheap A/B**: same module, mode 1, `WLR_RENDERER=pixman` — if touch
   works there, the gap is aquamarine, not libinput.
4. Worth doing later: teach `hid-multitouch` this vendor form properly, so no userspace
   shim is needed. That is a kernel change plus a flash, and the hard-brick guardrail
   (no `lk`, no `preloader`, no `boot0`) still applies.

## 8. Bugs I introduced and fixed, so they are not repeated

Every one of these cost a cycle; all are fixed in the tree now.

* `module_param(debug, …)` does not compile — `debug` is the kernel's own macro. It is
  `module_param_named(debug, debug_limit, …)`.
* In this kernel `input_attach_handler()` does **not** allocate the handle; `connect()` must
  do `input_get_device` + `input_register_handle()` + `input_open_device()` itself (evdev's
  `evdev_connect()` is the reference), and `disconnect()` must undo all three.
* Matching the CTP by USB id attaches to all three of its nodes. Match the **name**.
* Hardcoding the HID id `0018:0603:6E0C.0001` breaks on every rebind — the `.000N` suffix
  increments each time the device is re-probed (`.0001` → `.0002` → `.0003` observed).
  `sunstone-mt-fix.sh` now globs, and waits for the **input device** rather than the HID
  node: a probe still waiting on the panel's shared reset gpio leaves the HID node present
  with no input device, and the module then loads having attached to nothing.
* A single "have we seen a position" flag made the **first Y of each gesture** compute its
  delta against the *previous* gesture's Y — a pointer jump of hundreds of pixels at the
  start of every tap. X and Y need separate per-gesture validity.
* The button press must be **deferred** to the end of the first frame that carries a
  position, and the re-basing jump must precede it: a press is delivered at the pointer's
  position at that moment, so pressing at touch-down clicks wherever the pointer used to be.
* An early `single_touch` revision returned early for the position codes, so it published
  touches with **no position at all**.
* `deploy-module.sh` auto-`insmod`s, so pushing a new module and *then* running the load
  script silently loads the old parameters; and the load script reads
  `/lib/modules/$KVER/extra`, so a module must be deployed **there**, not only to `/tmp`,
  or the old build keeps being loaded.

## 9. State left on the device

* **Working:** display (DSI-1, rotated, `transform 1`), Hyprland on Panfrost GLES 3.0,
  boot-persistent via `sunstone-display-up.service` + `sunstone-session.service`, and touch
  as a **relative pointer** — taps and drags register, direction correct.
* **Not working:** taps do not land under the finger (acceleration, §6); true multitouch,
  two fingers and gestures do not work at all.
* Loaded: `sunstone_mt_fix` (`mode=2 rot=3 grab=1`, ko `8f5452bc5b0bd390…`, installed in
  `/lib/modules/7.2.3-dirty/extra`), plus `sunstone_pwr_fix`, `sunstone_drm_gate`,
  `panel_pwr_nt36523b`, `panfrost_sunstone`, `sunstone_gpu_fix`, `sunstone_bl_pwm/brt`.
* Units: `sunstone-display-up`, `sunstone-session`, `sunstone-mt-fix`,
  `sunstone-cursor-sync` all **enabled**; `sddm` **disabled** (it has never run — no
  `libQt6DBus.so.6`).
* Battery 3.885 V and charging (ibus 1.85 A). USB power fix still holding under load.
* **Not boot-verified.** The touch units and the module have never been through a
  power-cycle; a plain power-on is required (`power + vol-down` goes to Recovery, and
  `reboot` from the shell is forbidden — see `docs/CHECKPOINT.md`).
* `/tmp` helper scripts (`i2c.py`, `ctp_tapcheck.py`, `evdev-caps.py`, `set-mon.py`,
  `swipe-summary.py`, `sunstone_ctp_cmd.ko`) are tmpfs and will be gone.

## 10. Files

| Path | What |
|---|---|
| `linux/sunstone-mods/sunstone_mt_fix/sunstone_mt_fix.c` | the repair module; modes, rotation, warp |
| `linux/rootfs/usr/local/bin/sunstone-mt-fix.sh` | load/unload, waits for the CTP input device, `SUNSTONE_MT_MODE` |
| `linux/rootfs/etc/systemd/system/sunstone-mt-fix.service` | boot-persistent load (never yet boot-tested) |
| `linux/rootfs/usr/local/bin/sunstone-cursor-sync.sh` | polls `hyprctl cursorpos` into `cursor_x/y` |
| `linux/rootfs/etc/systemd/system/sunstone-cursor-sync.service` | the above, `Restart=always` |
| `linux/rootfs/etc/udev/rules.d/70-sunstone-touch.rules` | accel profile + physical size (both currently inert, see §6) |
| `linux/rootfs/root/.config/hypr/hyprland.lua` | tablet session config; has the `mouse:272` click-log binding used to prove taps reach the compositor |
| `docs/lab/hid-rdesc.py` | HID descriptor decoder; prints the protocol-A/B verdict |
| `docs/lab/swipe-summary.py` | net pointer motion per gesture — produced the `rot=3` calibration |
| `docs/lab/ctp_tapcheck.py` | raw `/dev/input` capture + CTP IRQ heartbeat (now takes event numbers) |
| `docs/lab/evdev-caps.py` | evdev capability dump; **its ioctl encoding is wrong** (every `EVIOCGBIT` returns EINVAL, on any device) — fix before using |
| `linux/sunstone-mods/sunstone_ctp_cmd/` | vendor-framed HID diagnostic channel; rebuilt artifact `eaa8388e…` reproduces the 09-24 hash |

## 11. Reproduce

```bash
export ACM_DEV=/dev/ttyACM1          # the QinHeng dongle owns ttyACM0!

bash docs/lab/rsh.sh 'systemctl start sunstone-display-up.service sunstone-session.service'
bash docs/lab/rsh.sh 'cat /sys/module/sunstone_mt_fix/parameters/{mode,rot,grab}'
bash docs/lab/rsh.sh 'grep "mt-eint       6" /proc/interrupts'   # CTP reports = this counter
bash docs/lab/rsh.sh 'python3 /tmp/ctp_tapcheck.py 60 event0'     # raw CTP reports
bash docs/lab/rsh.sh 'python3 /tmp/ctp_tapcheck.py 60 event3'     # republished pointer
bash docs/lab/rsh.sh 'cat /tmp/touch-click.log'                  # one line per tap
```

Guardrails unchanged: no `reboot`/`poweroff` from the shell; never `rmmod` the panel with a
DRM client attached; `deploy-module.sh` CHUNK=700 and it auto-insmods; `ACM_DEV` must point
at ttyACM1.
