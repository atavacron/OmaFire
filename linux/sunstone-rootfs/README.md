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
