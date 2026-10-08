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
* `etc/modprobe.d/sunstone-own-dt.conf`: blacklists the vendor-DT modules (alias autoload only).
* `etc/systemd/system/sunstone-wifi-retry.service`: stop-gap re-probe of mt7921s when it missed its firmware (remove once #21 builds mt7921s as a module).
* Tablet controls (no hardware keyboard), user `alarm`:
  - Bar buttons (command modules first in `bar.layout.right` of `~/.config/omarchy/shell.json`):
    Apps, Full screen, Close window (`usr/local/bin/sunstone-tablet apps|full|close`, which also
    has ws-prev/ws-next), and the on-screen keyboard toggle (`usr/local/bin/sunstone-osk`).
    Workspaces and the Omarchy menu are already tappable bar widgets.
  - squeekboard (stock layouts) runs for the session: `home/alarm/.config/hypr/sunstone-tablet.lua`
    (required from hyprland.lua after hypr.bindings) launches it.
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
