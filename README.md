# Omarchy on the Amazon Fire Max 11 (sunstone)

Native Omarchy running on an Amazon Fire Max 11: Arch Linux ARM, Hyprland and Omarchy's own
packages, on a mainline Linux kernel with our own device tree. No Fire OS underneath.

## Progress

### Hardware working

- Boots our own mainline kernel (7.2) from the boot slot through Amazon's stock bootloader, with Fire OS fully backed up and restorable
- Our own device tree, built from scratch, replaces Amazon's vendor one
- Display (2000×1200 LCD) with backlight control
- GPU: Mali-G57 MC2 with OpenGL ES 3.1 through Mesa's Panfrost driver, scaling 390 to 950 MHz on demand, and Hyprland renders on it
- Touchscreen with native multi-touch, plus the pen digitizer
- Wi-Fi and Bluetooth (MT7902 over SDIO), with SSH over the network
- Speakers through PipeWire
- Battery: percentage, charge state, current, temperature and time-to-empty in the status bar
- USB charging raised from the 500 mA cap to 15 W input
- Power key, volume keys and the case-cover lid switch
- Accelerometer with auto-rotate in all four orientations, touch follows
- Ambient light sensor with auto-brightness
- CPU frequency scaling, thermal sensors and the hardware watchdog
- Internal storage (eMMC), with a journaled root filesystem checked at every boot
- Hardware clock, so the time is right from the first seconds of boot
- Hardware video decoder (H.264, HEVC, VP9, AV1) through the SCP co-processor and the multimedia IOMMUs, verified bit-exact; 1080p60 plays without drops in GStreamer players such as Clapper, with the GPU untiling the frames
- USB serial console and zram swap

### Software working

- Omarchy themes, menu, notification shade, bar, lock screen and screensaver
- Standard Omarchy session: tty autologin into Hyprland through uwsm, apps launch from the menu
- Chromium and the desktop app set, with the system fully updated through pacman
- Clapper video player using the hardware decoder
- On-screen keyboard that floats over apps and appears only in text fields, with a Setup page for mode and style
- Tablet bar buttons: full screen, close, keyboard
- Power key opens the power menu; reboot is clean and returns to the desktop unattended
- Notifications: tap and swipe to dismiss
- Brightness panel with a draggable slider and an Auto switch, screen timeouts in Setup
- Kernel module trees shipped as pacman packages, so updates come from inside Linux
- Firewall on, NetworkManager for the Wi-Fi widget
- Claude Code installed and running on the tablet itself

### Next up

Microphones and headset audio, suspend and resume, USB-C host mode and PD, a real
coulomb-counting fuel gauge, hardware video for mpv and the browsers, then a shareable flashable
image.

## Where to look

- `docs/CHECKPOINT.md` — current state; it points at the newest dated checkpoint
- `docs/ROADMAP.md` — hardware table and planned work
- `docs/DTB-PORT.md` — how our own device tree is built and delivered
- `docs/USB-POWER.md` — the 15 W USB power fix
- `linux/sunstone-rootfs/` — files the port installs on the tablet
- `packaging/` — PKGBUILDs (kernel module trees, squeekboard-sunstone, ttfx)
- `tools/` — device tree checks and the tablet test harness
