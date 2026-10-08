# CHECKPOINT — 2026-09-24 04:20 UTC — Omarchy desktop live on Fire Max 11

## Scope and safety
Project-only work in `.`. No partition write, recovery flash, or
firmware change was made. The only live mutations were reversible runtime module loads, a runtime
`rmmod`/`insmod` of the panel after stopping labwc/seatd/foot, a PWM enable, and the temporary `/tmp`
helper files. The p20 boot slot and p21 recovery slot were untouched.

## Recovery/boot outcome
The operator reported **Amazon logo, no Fire OS** after a normal power-cycle. That is expected for the
custom p20 Linux slot; it is not evidence of a dead display. The bounded ACM wait then observed
`SHELL_UP Thu Sep 24 04:10:04 UTC 2026`.

Fresh device-side baseline:
- `Linux sunstone 7.2.3-dirty #7`, `systemd` PID 1.
- `/dev/mmcblk0p26` mounted read-write at `/`.
- `card0` is the Panfrost GPU device; `renderD128` is present.
- Panfrost log shows `Initialized panfrost 1.6.0` and clock `390000000`.
- The boot panel unit had loaded `panel_pwr_nt36523b` with safe `drm=0`; no `/dev/fb*` was present.
- Rootfs is unhealthy: ext4 reports unchecked filesystem and bitmap/group-descriptor inconsistencies.
  This is a pre-existing filesystem warning; it was not repaired in this run.

## Runtime display path
1. `sunstone_drm_gate` loaded successfully and logged the semantic `mmsys_dev_num 2 -> 1` patch.
2. `panel_pwr_nt36523b` was reloaded **after stopping labwc, foot, and seatd** with:
   `drm=1 seq=1 variant=0 vdo_mode=1 dcs_tail=0 orientation=2 pw_leden=1`.
3. Panel log: `341 writes`, `0 failed`, `105 ms settle`; card built as `/dev/dri/card1`; connector
   `card1-DSI-1` is `connected/enabled`.
4. `sunstone_pwr_fix` was transferred to `/tmp` and loaded successfully; it rerouted the panel/touch
   1.8 V rail to VAUX18. The panel log then showed pp1800 enabled, bias writes OK, and LP8556 `6 wrote,
   0 failed`.
5. `sunstone_bl_pwm` was loaded, `pwm-mtk-disp` loaded, PWM0 was enabled at period/duty `500000`, and
   `sunstone_bl_brt` loaded. Its later write returned `-6`; the panel module's own backlight replay
   was the successful one. This is recorded, not hidden.

## Desktop/session evidence
- `/tmp/labwc-try.sh` was transferred with device SHA-256 verification and mode `755`.
- `seatd` PID 1657, `labwc -s foot` PID 1664, and `foot` PID 1673 were alive.
- `/tmp/xdg/wayland-0` is a live Wayland socket.
- `wlr-randr` reports DSI-1 enabled, current mode `1200x2000`, and `Transform: 90`.
- `/dev/input/event0`, `event1`, and `event2` exist.
- Network is loopback-only: no `wlan0` or other non-loopback interface. This desktop is local-only.
- `omarchy` is installed at `/usr/bin/omarchy`; the current process is a minimal labwc session, not
  SDDM/Hyprland/Quickshell. The SDDM and NetworkManager units are failed, and `systemctl is-system-running`
  reports `degraded`.

## Input enablement follow-up
The first labwc trial inherited `WLR_LIBINPUT_NO_DEVICES=1`, so the compositor could not consume the
tablet touch nodes. After confirming three live HID-over-I2C event nodes, labwc, foot, and seatd were
restarted with that variable explicitly unset. The live labwc process then held open
`/dev/input/event0` and `/dev/input/event1`; its environment retained
`WLR_BACKENDS=drm,libinput`, `WLR_RENDERER=pixman`, `LIBSEAT_BACKEND=seatd`, and the 90-degree
output transform. This proves wlroots opened input devices; it does not by itself prove that physical
finger motion reaches the window move gesture.

## What is verified vs unverified
Verified from the live tablet: custom p20 Arch/Omarchy userspace, GPU render node, DRM card, panel
power/init/backlight, labwc, foot, Wayland socket, rotation, touch device nodes, and labwc's open
libinput file descriptors.

**Not verified:** the tablet glass itself. The operator must report whether it shows a lit rotated
labwc/foot desktop, a black/glow-only panel, or another visual state. Also unverified: touch input
behavior in the desktop and the ext4 health after this boot.

## Touch investigation paused — low battery (2026-09-24 04:42 UTC)

The operator then observed a visible terminal window and reported that a tap produced a small white
box on the right but no dragging. Labwc was restarted with `WLR_LIBINPUT_NO_DEVICES` unset and was
observed holding event0/event1, but two live `ctp_tapcheck.py` windows (40 s and 75 s) each returned
`events=0`; the `mt-eint` count stayed at 3329. A later 90 s capture was not started because the host
had lost `/dev/ttyACM0`. The work is paused for low battery; see
`docs/CHECKPOINT-20260924-0042-touch-paused-low-battery.md`. No new partition, recovery, firmware, or
persistent service changes were made.

## Recovery/rollback
Do not issue shell `reboot` or `poweroff`; this project has recorded those as unsafe. The runtime
panel/compositor state is reversible by stopping `labwc`, `foot`, and `seatd`, then reloading the
panel with the boot-safe `drm=0` parameters. A normal physical power-cycle returns to p20's boot-safe
panel state. No flashing or partition mutation is required for rollback.

## Next action
Observe the glass now and report one of: `desktop`, `black/glow`, `logo`, or `other`. If the desktop
is visible, the next controlled step is a touch/input check. If it is glow-only, stop retrying reloads
and diagnose the panel/backlight path before attempting persistence.
