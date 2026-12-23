# sunstone-rootfs

Files this port installs on the tablet's root filesystem (p26), at the same paths. This is
the source of truth for the shareable image; install with `install -D -m 0644` to `/`.

* `etc/systemd/system/sunstone-vendor-dt-modules.service`: loads the vendor-DT-only modules
  (replaces `/etc/modules-load.d/sunstone-gpu.conf`, which is renamed to `.disabled`).
* `usr/local/bin/sunstone-usb-power.sh` + `etc/systemd/system/sunstone-usb-power.service`:
  raise the RT9467 USB input limit to 3.0 A (reg 0x03 only; never charge current). Finds the
  bus by its controller (11e00000.i2c), checks the chip ID, works on both DTs. Its old
  `05-vendor-dt-only.conf` drop-in is removed (kept in `/root/lab/disabled-dropins/`).
* `sunstone-session.service` (Hyprland as alarm on the DSI panel) now runs on both DTs: its
  `05-vendor-dt-only.conf` drop-in is removed (kept in `/root/lab/disabled-dropins/`). The
  unit's own drop-ins (SUNSTONE_SESSION_USER=alarm etc.) stay.
* Boot stall fix (2026-10-11), symlinks to /dev/null (copy with `cp -P`, not `install`):
  `etc/systemd/system/serial-getty@ttyS0.service` and `serial-getty@console.service` (LK appends
  `console=ttyS0,921600n1`; the getty generator then waits 90 s for a UART that never becomes a
  udev device, and for /dev/console). Omarchy's zram swap works since kernel #23 (CONFIG_ZRAM);
  its config is no longer masked.
* Case cover (v2-AA, gpio-keys SW_LID): `etc/systemd/logind.conf.d/15-sunstone-lid.conf`
  (since 2026-10-21 logind suspends on the lid, on the charger too) and two binds at the end of
  `home/alarm/.config/hypr/sunstone-tablet.lua` (closed → `omarchy-brightness-display off`,
  opened → `on`), keyed on the input device name `switch:on/off:gpio-keys`: Hyprland matches
  switch binds by device name, and Omarchy's "Lid Switch" (the ACPI laptop name) never fires here.
* Shutdown (2026-12-19, `docs/CHECKPOINT-20261219-shutdown-hang.md`): four drop-ins.
  `etc/systemd/system/iio-sensor-proxy.service.d/20-stop-after-session.conf` and
  `etc/systemd/system/bluetooth.service.d/20-stop-after-session.conf` (`After=user@1000.service`,
  so at shutdown the session stops first and these daemons after it),
  `etc/systemd/system/iio-sensor-proxy.service.d/30-type-simple.conf` (`Type=simple`: SIGTERM +
  exit is the stop, no bus-name release), and `etc/systemd/system.conf.d/20-sunstone-shutdown-watchdog.conf`
  (`ShutdownWatchdogSec=30s`; Omarchy leaves it at 10 min). Cause: `poweroff` on battery hung in
  PID 1 once while PID 1 and the user manager tore down the session's D-Bus clients and the
  broker concurrently. `dbus-broker` is deliberately not ordered (`user@1000` is already
  `After=dbus-broker`). "Reboots when on USB" is a different thing — the PMIC's charger
  auto-power-on, see the checkpoint.
* Video decode (2026-12-20, `docs/CHECKPOINT-20261220-video-decode-fix.md`): Mesa 26.3.2's
  panfrost imports the decoder's tiled NV12 (MediaTek 16L32) and detiles it with a compute pass,
  but that pass recurses forever and takes every GL sink down with SIGSEGV (upstream `19022985a132`).
  `usr/local/bin/sunstone-mesa-mtk-detile` flips the one instruction responsible, by SHA-256 of
  `libgallium` (copy, patch, verify, rename), so `glimagesink`, Clapper and anything else that
  imports the frame into GL get the hardware decode directly. It runs from
  `etc/systemd/system/sunstone-mesa-mtk-detile.service` (enabled at image build; before the
  autologin getty, every boot) and from `etc/pacman.d/hooks/sunstone-mesa-mtk-detile.hook` (after
  every mesa transaction). A Mesa build it does not recognise is left untouched and gets the
  fallback instead: `/etc/environment.d/95-sunstone-video-sink.conf`
  (`GST_PLUGIN_FEATURE_RANK=waylandsink:300,glimagesink:0`) and a `/usr/local/bin/clapper` wrapper,
  installed from the templates in `usr/local/share/sunstone/video-fallback/`: hardware decode, CPU
  detile, no crash. The source fix, for a Mesa rebuild or upstream, is
  `usr/local/share/sunstone/mesa-mtk-detile/panfrost-mtk-detile-recursion.patch`. `pacman -Qkk
  mesa` reports `libgallium` as altered: that is this. Check with `tools/video-check.sh` (on the
  tablet). The 2026-12-19 user drop-in and Clapper wrapper are gone (an installed tablet keeps
  the drop-in until it is deleted; it only costs the GL path).
* Fingerprint reader (2026-12-20, `docs/FINGERPRINT.md`): `etc/udev/rules.d/71-sunstone-goodix-fp.rules`
  gives `/dev/goodix_fp` (the power-key sensor's handle: power, reset, interrupt) to the `teeclnt`
  group, the one that reaches `/dev/tee0`; the sensor's SPI bus belongs to the secure world, so the
  handle is useless without the TEE. The reader's driver is `packaging/libfprint-sunstone`
  (libfprint with `goodix-tee`); the Fire OS trusted applications it talks to are
  `packaging/fireos-optee-tas`, device-provided and not bundled.
* Clock (2026-10-22; default changed to UTC 2026-12-19): `etc/localtime` → `UTC` (a symlink,
  copied with `cp -P`; the image ships a zone-neutral default — set yours with
  `timedatectl set-timezone`, or at first boot via `sunstone-setup-apply`) and
  `etc/systemd/timesyncd.conf.d/10-sunstone-nist.conf` (NIST's servers, three sites; Arch's
  pool stays the fallback). The Omarchy shell reads the zone at start: restart it after a change.
* Suspend (2026-10-19, s2idle only): `etc/systemd/sleep.conf.d/10-sunstone-s2idle.conf` (the
  firmware refuses deep) and the systemd-sleep hooks under `usr/lib/systemd/system-sleep/`
  (install 0755): `sunstone-wifi` unloads mt7921s before sleep and loads it after, as its own
  resume fails with "driver own failed"; `sunstone-usb-gadget` (2026-10-21) drops the gadget
  pullup across sleep, as mtu3 refuses to suspend (-EBUSY) while a host has it configured;
  `sunstone-networkmanager` (2026-11-01) wakes NetworkManager on resume if it still reports
  itself asleep (it once missed the resume and left wlan0 unmanaged, reason 73);
  `sunstone-session` (2026-10-21) ends the screensaver before sleep and records the wake time
  in `/run/sunstone-sleep` for `usr/local/bin/sunstone-power-key`, which `sunstone-tablet.lua`
  binds (press and release) in place of Omarchy's power-key bind. Power key (2026-10-30, after
  omarchy-mobile's `omamobile-keys`): a short press locks and blanks, or lights the screen; held
  0.6 s, the system menu; the press that wakes the tablet only lights the screen. It judges the
  screen at key-down (Omarchy's idle wake lights it before the release), checks the lock through
  `omarchy-hyprland-session-locked` (`omarchy-shell lock isLocked` prints Qt's locale warning
  under `LANG=C`), calls squeekboard up whenever it lights the lock, and logs each decision
  (`journalctl -t sunstone-power-key`). `misc.key_press_enables_dpms = false`. Omarchy locks
  before every sleep (`omarchy-sleep-lock`, on again 2026-10-30). The lock screen is typed on
  with squeekboard: `hl.layer_rule({ match = { namespace = "^osk$" }, above_lock = 2 })` in
  `sunstone-tablet.lua` draws it above the lock, and
  `home/alarm/.local/state/omarchy/toggles/lock-system-osk` tells the lock (omarchy-arm) to hide
  its own keypad (`9acac7f8`, a finger tap shows it), call squeekboard up on a tap, and put it
  away after unlock. Lock PIN (2026-10-31, omarchy-arm `omarchy-lock-pin`, Setup > Security >
  Lock PIN): with a PIN set the lock shows a number pad instead and folds squeekboard, and
  `sunstone-power-key` does not call it up ("ABC" on the pad brings the password and keyboard
  back).
  Quick settings (2026-10-31, omarchy-arm `omarchy.quick-settings`): a swipe down from the top
  edge (`sunstone-tablet.lua`, hyprgrass) or the bar's gear button opens a sheet of brightness and
  volume sliders and toggle tiles. The gear is a command module `sunstone.quick` in the tablet's
  bar profiles (`~/.config/sunstone/bar-{landscape,portrait}.json` and the live
  `~/.config/omarchy/shell.json`, state on the tablet, not in this overlay). **Removed again the
  same day, with the other four tablet buttons** (full screen, close window, keyboard, rotation
  lock; the operator's call once the sheet existed): the sheet has keyboard and rotation lock,
  swipe down replaces the gear, and three-finger swipes down / up close / maximize the window
  (`sunstone-tablet.lua`). The command modules below and `sunstone-rotation.qml` stay in the
  tree for anyone who wants them back in a bar profile. Backups: `~/bar-bak-20261031/`.
  Also out of the bar's centre group the same evening: `omarchy.indicators`, the toggle icons
  that unfold on hover left of the clock (a stylus or a finger on the bar brought them up); the
  sheet shows and switches those states now.
* `home/alarm/.config/systemd/user/rqs-tablet.service` (+ `default.target.wants/` link, 2026-11-01):
  the Quick Share receiver (`packaging/rquickshare-sunstone`, `rqs-tablet serve`). The tablet is
  visible to Android phones as its hostname; an incoming transfer shows an Omarchy toast with the
  phone's code, a tap accepts, the files land in `~/Downloads` (a second toast opens them); text
  goes to the clipboard. Sending: the menu's Share rows (omarchy-arm `omarchy-menu-share` picks a
  device from `rqs-tablet devices`). The overlay's build rule installs it as 0644, as any file.
* The floating close X is not shipped. It was `omarchy.window-close`, turned on by
  an empty `home/alarm/.local/state/omarchy/toggles/window-close-button`, for apps
  with no close control of their own. A three-finger swipe down still closes the
  focused window (`sunstone-tablet.lua`).
* sudo (2026-10-21): `etc/sudoers.d/10-sunstone-wheel` (install 0440) — `%wheel ALL=(ALL:ALL)
  ALL`. Stock `/etc/sudoers` leaves wheel commented out and Omarchy's drop-ins assume the
  installer enabled it, so `alarm` had no sudo at all.
* Auto-rotate (v2-AB, MC3416 accelerometer → iio-sensor-proxy): `usr/local/bin/sunstone-autorotate`,
  launched from `sunstone-tablet.lua`. Follows `monitor-sensor --accel` and sets DSI-1's and the
  touchscreen's transform together (normal 0, left-up 1, bottom-up 2, right-up 3); `lock|unlock|
  toggle|status`, `set 0-3`. The follower records the last orientation it saw in
  `~/.config/sunstone/rotation-seen`, so unlocking turns the panel to the way the tablet is held.
  Bar button (2026-10-13): `home/alarm/.config/omarchy/bar/modules/sunstone-rotation.qml`, a QML
  module after the keyboard button in `bar.layout.right` (and in both `bar-{landscape,portrait}.json`
  profiles): `{"id":"sunstone.rotation","type":"qml","source":"~/.config/omarchy/bar/modules/
  sunstone-rotation.qml","fontSize":20}`. Tap toggles the lock (screen-rotation icon, highlighted
  lock icon when locked). It is QML, not a command module, because a command module only re-runs
  its exec on its interval, so its icon would lag the tap. It must run inside the session (iio-sensor-proxy's polkit rule only
  lets the active session claim the sensor; from SSH: "Sensor claim not allowed"). Per-orientation
  bar profiles in `~/.config/sunstone/bar-{landscape,portrait}.json` (+ `bar-current`), applied with
  Omarchy's `omarchy-shell-config` commit: portrait is 600 logical px wide, so its first profile
  drops agents and monitor and shortens the clock to HH:mm (weather fits after the clock). A
  screensaver that is up when the tablet turns is closed (it was sized for the old width).
  Floating windows (Omarchy's TUI.float apps etc.) keep their size and position through a
  rotation, so they are shrunk to the usable area (monitor minus reserved edges: bar, on-screen
  keyboard; 10 px margin) and re-centred; they do not grow back. Tiled windows re-layout by
  themselves.
* Kernel modules come from pacman packages, never by hand: `packaging/linux-sunstone-modules`
  (`linux-sunstone23-modules`, `linux-sunstone22-modules`). kernel-modules-hook's
  linux-modules-cleanup.service deletes every unowned /usr/lib/modules tree but the running
  kernel's after each boot; it stays enabled (stock) because the trees are owned.
* `etc/modprobe.d/sunstone-own-dt.conf`: blacklists the vendor-DT modules (alias autoload only).
* `etc/systemd/system/sunstone-wifi-retry.service`: stop-gap re-probe of mt7921s when it missed its firmware (remove once #21 builds mt7921s as a module). Dev device only: `image/build-rootfs.sh` leaves it, `sunstone-session-switch` and `sunstone-nm-switch` off the image.
* `etc/systemd/system/sunstone-pacman-init.service`: creates the device's own pacman keyring on
  first boot. The image ships without one (a build-time keyring would share its private master
  key across every tablet); enabled by the image's `finish` phase.
* `etc/sunstone-rootfs`: the marker the p20 initramfs looks for before it switches root into a
  partition (`ROOT_MARKER`, `linux/initramfs/init`). The tablet's hand-grown p26 had it placed by
  hand; the image carries it from here.
* `usr/local/sbin/sunstone-grow-root` + `etc/systemd/system/sunstone-grow-root.service`: grow the
  root ext4 online to fill its partition, every boot (no-op once it fills it). The installer's
  image is sized to its contents (`image/make-userdata-img.sh`), not to the owner's userdata
  (64 GB and 128 GB models differ); enabled by the image's `finish` phase.
* Tablet controls (no hardware keyboard), user `alarm`:
  - Bar buttons (command modules first in `bar.layout.right` of `~/.config/omarchy/shell.json`):
    Full screen, Close window (`usr/local/bin/sunstone-tablet full|close`, which also has
    apps/ws-prev/ws-next), and the on-screen keyboard toggle (`usr/local/bin/sunstone-osk`), then the
    rotation lock (see Auto-rotate).
    Workspaces and the Omarchy menu are already tappable bar widgets; the Apps button was
    dropped (2026-10-09) because the Omarchy menu at the far left is the app launcher.
  - squeekboard (stock layouts) runs for the session: `home/alarm/.config/hypr/sunstone-tablet.lua`
    (required from hyprland.lua after hypr.bindings) launches it.
  - Keyboard look: `sunstone-osk start` (the session launch line) regenerates
    `home/alarm/.config/gtk-3.0/gtk.css` (colours for squeekboard's `sq_view`/`sq_button`/`#Return`;
    no other GTK3 app has those nodes) and a squeekboard-only theme,
    `home/alarm/.local/share/themes/Sunstone-OSK` (Adwaita-dark + the solid panel colour), then runs
    squeekboard with `GTK_THEME=Sunstone-OSK:dark`. `sunstone-osk style dark|light` (Setup >
    Keyboard > Style) saves the choice in `~/.config/sunstone/osk-style` and restarts it.
  - `sunstone-osk watch` (session start, one per session) hides the keyboard when focus leaves
    every window: closing the window being typed in sends squeekboard no "left the text field"
    signal. Not while the session is locked: the lock takes focus too, and its password field
    may have just called the keyboard up; there it turns auto-show back on instead. It also
    turns auto-show off while a window whose class is listed in `~/.config/sunstone/osk-noautoshow`
    has focus (default `TUI.float`, `org.omarchy.screensaver`): a terminal always asks for text
    input, even a TUI that never needs typing (Disk Usage, Bluetooth). The bar's keyboard button
    still opens it there (e.g. a WiFi password in impala).
  - Files (Nautilus): `gsettings set org.gnome.nautilus.preferences click-policy single`, so one tap
    opens a folder/file (default is double-click); long-press opens the context menu.
  - Keyboard placement: `sunstone-osk mode overlay|terminal|reserve` (Setup > Keyboard > Mode,
    saved in `~/.config/sunstone/osk-mode`, default overlay). Overlay floats the keyboard over
    every app, which keeps the whole screen; terminal floats it except over terminals, which are
    pushed up so their prompt line stays visible; reserve is stock behaviour (apps end above it). Stock squeekboard hard-codes the reserved
    space, so overlay needs `squeekboard-sunstone` (`packaging/squeekboard-sunstone/`, built
    natively on the tablet with makepkg; provides/conflicts squeekboard, rebuild when the repo
    version moves), which reserves none when `SQUEEKBOARD_OVERLAY=1` - except for terminal text fields
    (patch 0101) unless `SQUEEKBOARD_TERMINAL_RESERVE=0` (patch 0102, pkgrel 6.2; mode overlay).
  - Touch gestures (hyprgrass-sunstone) only load into the Hyprland they were built for.
    `usr/local/bin/sunstone-hyprgrass-rebuild [--if-needed]` rebuilds and installs them for the
    installed Hyprland from `usr/local/share/sunstone/hyprgrass-sunstone/PKGBUILD` (a copy of
    `packaging/hyprgrass-sunstone/PKGBUILD`: keep the two identical), run as alarm.
    `home/alarm/.config/omarchy/hooks/post-update.d/sunstone-hyprgrass` runs it from Update >
    Omarchy after the package upgrade. The package used to depend on exactly one Hyprland, which
    made the 0.57.0 -> 0.57.1 upgrade refuse the whole transaction (2026-11-05).
  - `sunstone-osk fit` (session start, one per session, `sunstone-tablet.lua`) follows
    squeekboard's `Visible` property: while the keyboard is up, the focused floating window it
    would cover is moved and if need be shrunk to end above it (below the bar), and put back when
    it hides. Without it, Omarchy's floating terminal (Update, Install...) ran under the overlay
    keyboard with its lower half hidden (2026-11-05); a reserved zone only pushes tiled windows.
  - A row of tablet keys on squeekboard sending F13-F19 was tried and dropped: Hyprland ignores
    keybinds from the input method's virtual keyboard (squeekboard is the IME), so window actions
    must not depend on on-screen keys. The layouts are kept in `/root/lab/squeekboard-tablet-row/`.
  - Hyprland uses the Lua config here: dispatchers from scripts go through
    `hyprctl eval 'hl.dispatch(hl.dsp....)'` (`hyprctl keyword`/legacy dispatch are refused).
  - Size: `~/.config/hypr/monitors.lua` DSI-1 scale 2 (was 1.25; logical 1000x600 landscape) and
    `omarchy-display-text-size 16` (shell `~/.config/omarchy/shell.toml` [font] base-size 16, GTK
    factor, terminal font). The bar's command modules take a fixed `fontSize` (default 12, not
    scaled with base-size): set to 20. `input.lua`: touch transform 1.
  Originals of the edited user files are in `/root/lab/{hypr-*.lua,omarchy-shell.json}.orig`.
* Networking: NetworkManager (what the Omarchy network widget and panel use) instead of
  systemd-networkd + wpa_supplicant@wlan0. `usr/local/sbin/sunstone-nm-switch` did the one-time
  move: builds an NM profile from `/etc/wpa_supplicant/wpa_supplicant-wlan0.conf` on the device
  (root-only, 600; the passphrase never leaves the device), switches, and rolls back if the
  gateway does not answer. Do not stop `systemd-networkd` while NM owns wlan0: on the way out
  networkd removed the NM-assigned IPv4 address (fixed with `nmcli connection up <ssid>`).
  `sunstone-wifi-retry.service` no longer restarts wpa_supplicant (NM picks the device up).
* Idle: Omarchy "stay awake" is on (`omarchy-toggle-idle stay-awake`, state file
  `~/.local/state/omarchy/indicators/stay-awake`). Until the power key is described (MT6359 keys)
  and touch can wake the panel, the screensaver/lock/DPMS cycle leaves the tablet dark with no way
  back on the device; recovery is `hyprctl dispatch 'hl.dsp.dpms({ action = "enable" })'` and,
  if locked, restarting `sunstone-session` (the lock has no IPC unlock by design).
* Desktop session (2026-10-09): the standard Omarchy path instead of seatd + sunstone-session.
  - systemd-logind unmasked (it was masked in September so seatd could take the seat; that left
    no logind session, so no `user@1000.service`, so `uwsm-app` - the Apps menu launcher -
    failed with "Failed to connect to user scope bus").
  - `etc/systemd/system/getty@tty1.service.d/autologin.conf`: autologin `alarm` on tty1.
    `getty@tty1.service` must also be enabled (`systemctl enable getty@tty1`): it was disabled
    on this rootfs, so the first boot after the switch came up with no desktop.
  - `home/alarm/.bash_profile`: on tty1, `exec uwsm start -g -1 -e -D Hyprland hyprland.desktop`
    (Omarchy's own session command), logging to `$XDG_RUNTIME_DIR/uwsm-*.log`.
  - `sunstone-session.service` disabled (kept). `usr/local/sbin/sunstone-session-switch` did
    the move with rollback.
  - `python-pyxdg` was missing (uwsm depends on it; `ModuleNotFoundError: No module named 'xdg'`).
* Missing dependencies: the rootfs had ~140 packages' dependencies missing (earlier `-dd`
  installs). Installed the subset that needs no upgrade of installed packages and is still on the
  mirror (172 packages; Chromium, xdg-terminal-exec, mpv, nvim, ...). Held back for a full system
  update: pipewire-pulse, frei0r-plugins, gst-plugin-gtk, and the dependents of 8 packages no
  longer on the mirror (hunspell, libcupsfilters, libheif, python-cairo, python-urllib3, rsync,
  cifs-utils, xorg-server). The sync db dates from 2026-09-27.
* Chromium: `home/alarm/.config/chromium-flags.conf` adds `--enable-wayland-ime
  --wayland-text-input-version=3` (on-screen keyboard) and `--no-first-run` (the first-run window
  is taller than the 600 px logical screen; its button was off-screen).
* On-screen keyboard auto-show: gsettings `org.gnome.desktop.a11y.applications
  screen-keyboard-enabled true`, and `omarchy-fcitx5.service` (user) disabled - fcitx5 held the
  single input-method slot, so squeekboard never saw text fields.
  Qt apps need `QT_IM_MODULE=wayland` (2026-10-22): Omarchy's environment.d sets `fcitx`, so with
  fcitx5 off every Qt text field - the shell's polkit password prompt, Wi-Fi password, Qt apps -
  never asked for the keyboard. `home/alarm/.config/environment.d/90-sunstone-osk.conf` (the user
  systemd environment, so apps launched through it) and `hl.env` in `sunstone-tablet.lua` (what
  Hyprland starts itself, the shell included). Verified: polkit prompt shows the keyboard with
  `wayland`, not with `fcitx`; foot and Chromium (`--enable-wayland-ime`) already did. Not
  covered here: the Omarchy menu's filter line is a key catcher, not a text field; omarchy-arm
  `483d539d` (`shell/Ui/OnScreenKeyboard.qml`) shows the keyboard on a tap there, and in the
  emoji, clipboard and reminder pickers, and keeps the overlay above it. `sunstone-osk start`
  runs squeekboard with `SQUEEKBOARD_LAYER=overlay` (squeekboard-sunstone 6.3, patch 0103) so
  the keyboard draws above full-screen overlays.
* Touch gestures (2026-10-22): `home/alarm/.config/hypr/sunstone-tablet.lua` loads hyprgrass
  (`packaging/hyprgrass-sunstone`, `/usr/lib/libhyprgrass.so`, built for hyprland 0.56.2 only):
  edge swipe in from the right/left → next/previous workspace, up from the bottom → the apps
  menu; 3 fingers left/right → workspace (follows the fingers), down → close, up →
  maximize/restore. Hyprland's own `gestures.workspace_swipe_touch` needs an outer gap or border
  to find the edge, and this layout has neither. The binds sit behind a "hyprgrass loaded"
  check, as Hyprland loads plugins after a first pass over the config. The bar only moves in
  Omarchy's layout edit mode (omarchy-arm `8c61e4da`, Setup > Edit layout), so swipes across it
  never relocate it; `home/alarm/.config/omarchy/hooks/layout-edit.d/sunstone-edge-gestures`
  turns the edge swipes off while editing (a side bar lies in the edge zone).
* Cursor hidden (2026-12-19): `home/alarm/.config/hypr/sunstone-tablet.lua` sets
  `cursor:inactive_timeout = 1`, so the pointer vanishes a second after it stops moving. There is no
  mouse on this tablet, so nothing moves it and it stays gone; `cursor:hide_on_touch` (Hyprland's
  own default, left alone) keeps a tap from bringing it back. Verified with
  `hyprctl getoption cursor:inactive_timeout` → `1.000000, set: true` after a reload.
* Windows: Omarchy's single-window square aspect toggle is not seeded
  (`image/omarchy-install.sh` removes `single-window-aspect-ratio.lua` from
  `/etc/skel` and the image user; a lone window was a centered square on the
  1000×600 landscape screen). The bar's corners button maximizes
  (keeps the bar) instead of fullscreen (covered the bar; no Esc key to leave it).
* `usr/local/bin/sunstone-hx`: run a command inside alarm's session (Wayland, Hyprland IPC,
  session bus, OMARCHY_PATH) from root, for maintenance over SSH.
* Screensaver and screen timeouts (2026-10-09):
  - `ttfx` (Omarchy's screensaver renderer, upstream x86_64-only) packaged for aarch64:
    `packaging/ttfx/PKGBUILD`, `tools/build-ttfx-aarch64.sh` (static musl cross-build of
    omacom/ttfx; upstream's 45 tests pass on the tablet). Installed as `ttfx 0.5.0-1`.
  - omarchy-arm (branch sunstone-touch-notifications), installed into /usr/share/omarchy (originals
    in `/root/lab/omarchy-orig/` and `/root/lab/omarchy-*.orig`):
    `omarchy-launch-screensaver` fits the font to the monitor (6pt here, 18pt cap) and turns
    on-screen keyboard auto-show off while it runs; `omarchy-screensaver` exits on a click/tap
    (mouse reporting) and restores auto-show once its terminal is gone; the idle service gains an
    optional `displayOff` timeout (DPMS off, via `omarchy-brightness-display off`), `"never"` for
    any step, and re-arms on timeout changes; `omarchy-idle-set` (+ `/usr/bin` symlink) and the
    menu page Setup -> Screen timeouts.
  - Settings here: screensaver 120 s, display off 300 s, lock never; stay-awake off. Wake the
    display with the Power key (the touchscreen is powered down with the panel).
  - `usr/local/bin/sunstone-osk autoshow on|off` toggles squeekboard's auto-show (gsettings).
* Sound (2026-10-12, kernel #24 + modules pkgrel 4): ALSA UCM for card "sunstone" in
  `usr/share/alsa/ucm2/conf.d/sunstone/sunstone.conf` + `usr/share/alsa/ucm2/Amazon/sunstone/`
  (init.conf: DL2 -> ADDA DL (O176 I070, O177 I071), Headset Volume 10 = 0 dB; HiFi.conf:
  device Speaker = `HP Mux` Audio Playback on PCM 0; the GPIO amplifiers take the MT6359 HP output).
  Unowned files under /usr/share/alsa/ucm2 (alsa-ucm-conf ships nothing at these paths).
  WirePlumber: profile HiFi, sink "Built-in Audio Speakers" (default). The ACP pro-audio probe logs
  harmless UL8_FE/ETDM1_IN hw_params -22 errors at WirePlumber start (capture not set up yet).
* Ambient light / auto-brightness (2026-10-12): LTR-578ALS at i2c3 0x53 via ltrf216a.ko (modules
  pkgrel 6 with kernel-24 patch 0003, DT node `light-sensor@53` compatible liteon,ltr578 in v2-AF;
  lux = 0.8 x data / (gain x int) from the datasheet, no window factor applied). iio-sensor-proxy
  exposes it; `usr/local/bin/sunstone-autobrightness` (launched by sunstone-tablet.lua) maps lux
  to the backlight through a log curve (0 lux 20 % … 700 lux 100 %), ignores < 4-point changes,
  ramps in 5 steps, re-evaluates every 10 s, and leaves a manual brightness change alone for
  10 min. `lock|unlock|toggle|status` as autorotate (lock file ~/.config/sunstone/brightness-lock);
  `set N` (lock + omarchy-brightness-display N%), `auto` (unlock, "resume" line into the follower's
  FIFO → immediate re-apply, level in the OSD 3 s) and `resume` (auto without the OSD). Setup >
  Brightness opens the shell panel `omarchy.brightness` (tools/omarchy-arm
  shell/plugins/panels/brightness: draggable slider → brightnessctl + lock, Auto switch → resume/
  lock, state re-read every second; tap outside or Esc closes) (tools/omarchy-arm commit after 792fa34).
* Text to speech (2026-10-13): system-wide through speech-dispatcher, which Omarchy and apps
  call (spd-say, Chromium's speechSynthesis with `--enable-speech-dispatcher` in
  `home/alarm/.config/chromium-flags.conf`, Orca). `home/alarm/.config/speech-dispatcher/speechd.conf`
  makes Piper the default module (piper-tts-sunstone, packaging/piper-tts-sunstone: voices
  en_US-lessac-medium default, en_US-ljspeech-medium public domain) with espeak-ng as the fallback
  (`spd-say -o espeak-ng`). A user speechd.conf replaces the system one, so it lists only what
  differs from the defaults. Piper starts speaking ~0.7 s after a request and synthesizes ~5x
  faster than real time on the CPU. Fire OS used IVONA TTS (com.ivona.tts.oem), also CPU
  software: the tablet has no speech hardware.
