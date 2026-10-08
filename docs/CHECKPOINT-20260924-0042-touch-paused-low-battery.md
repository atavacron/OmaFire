# CHECKPOINT — 2026-09-24 04:42 UTC — touch investigation paused; tablet battery low

## Stand-down state
The operator requested that work stop because the tablet battery is too low. No further live
probing, reboot, panel reload, power-cycle, or HID rebinding is authorized from this checkpoint.
Do not leave the tablet on host USB unattended.

## Last confirmed desktop state
The live p20 Arch/Omarchy session had been verified immediately before the touch investigation:

- Linux `7.2.3-dirty`, systemd PID 1, `/dev/mmcblk0p26` mounted read-write at `/`.
- Panfrost `renderD128` present; DRM connector `card1-DSI-1` enabled at `1200x2000`.
- Runtime panel path was loaded reversibly: DRM gate, `panel_pwr_nt36523b` with picture parameters,
  `sunstone_pwr_fix`, PWM/backlight helpers. The panel reported 341 DCS writes, 0 failed.
- `seatd`, `labwc`, and `foot` were alive; `/tmp/xdg/wayland-0` existed.
- `wlr-randr` reported output transform `90`.
- Network was loopback-only; this was a local desktop, not a networked Omarchy session.
- The operator subsequently saw a terminal window on the glass and reported that a tap produced a
  small white box on the right, with no window dragging.

## Input investigation

### Compositor-side change
The first labwc trial had inherited `WLR_LIBINPUT_NO_DEVICES=1`. After confirming the event nodes,
`labwc`, `foot`, and `seatd` were restarted with that variable explicitly unset. The live labwc
process held `/dev/input/event0` and `/dev/input/event1` open, with:

- `WLR_BACKENDS=drm,libinput`
- `WLR_RENDERER=pixman`
- `LIBSEAT_BACKEND=seatd`
- output transform `90`

This proves wlroots opened the input devices; it does **not** prove that a physical gesture reached
the compositor.

### Live raw-input captures
`docs/lab/ctp_tapcheck.py` was transferred to the tablet as `/tmp/ctp_tapcheck.py` with a device-side
SHA-256 check. The live device exposed:

- `event0`: `hid-over-i2c 0603:6E0C` (multitouch)
- `event1`, `event2`: `hid-over-i2c 0603:6E0C Stylus`

A 40-second capture returned `events=0`; the CTP IRQ tuple stayed `(22, 3329)`.
A second 75-second capture likewise returned `events=0`; the IRQ tuple stayed `(22, 3329)`.
The corresponding `/proc/interrupts` line was:

```text
22:       3329 ... mt-eint       6 Level     hid-over-i2c
```

The operator's tap/drag symptom and the white box are user-observed. They were not inferred from a
screenshot. The captures did not independently prove that a finger was moved during each exact time
window, so that coordination remains unverified.

A later 90-second controlled capture was **not started**: the host no longer had `/dev/ttyACM0`, so
`acm.py` failed before sending the command. This is a host-channel failure, not evidence about the
tablet's current power, display, or input state.

## Working diagnosis and boundary
The live evidence places the failure below the window manager: labwc has input device handles, but
Linux receives no input events and the CTP interrupt count does not advance. The current leading
hypotheses remain:

1. The Novatek CTP is not application-ready or lacks a required vendor initialization/firmware
   handshake; this is supported by the flat IRQ count and prior project experiments.
2. If the controller begins asserting after the right vendor init, the Linux HID layer may still
   discard reports because of the previously observed 79-byte/768-byte report-size mismatch.

Neither root cause is proven by this session. The small white box is not a successful drag event.
Do not keep retrying the already-negative mode sweeps merely to make the UI look responsive.

## What was and was not changed
Changed on the tablet during the desktop trial:

- Reversible runtime module loads/reload of the DRM gate, panel, power/backlight helpers, and
  temporary `/tmp` helper files.
- Runtime restart of `labwc`, `foot`, and `seatd` with input enabled.
- No partition write, filesystem repair, recovery flash, firmware write, or permanent service/config
  change was made. p20 and p21 were not modified.

The last tracked background processes were all exited. There is no live capture still running.

## Resume procedure after charging

1. Keep the tablet disconnected from host USB while charging; do not run a live probe at low battery.
2. Reconnect USB and physically power-cycle **without holding Volume Down**; this requests the normal
   p20 path. Do not use shell `reboot` or `poweroff` for this project.
3. Wait for an echoing shell marker, then record PID 1, root mount, DRM connector, and the CTP IRQ
   baseline.
4. Run one bounded read-only CTP event/IRQ capture while the operator taps once. Do not run another
   mode sweep first.
5. If IRQ advances but Linux events remain zero, investigate the HID report-size path next. If IRQ
   remains flat, pursue vendor CTP application-ready/firmware evidence.
6. Only after raw events are observed should retest labwc title-bar drag and then make the runtime
   desktop path persistent.

## Safety boundary
This is a pause checkpoint, not a completion claim. The touch path and on-glass drag remain
unresolved. The tablet must be charged before any further live work.
