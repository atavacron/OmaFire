# CHECKPOINT — 2026-09-28 10:00 — cold boot reaches the desktop, taps work, Grok CLI installed

**Resume here.** Tablet state at checkpoint: Linux boot of 13:25 UTC (a cold boot), desktop up,
touch working as a real touchscreen, and taps working in the Omarchy bar. Kernel #19 is unchanged,
and so are the boot and recovery partitions. Everything below is rootfs (p26) only. Background and
the earlier part of today: `docs/CHECKPOINT-20260928-hyprland-abi.md` §5-§6b.

Goal driving this work: a **shareable image** that reaches a working desktop from **power-off**
(most owners keep the tablet off), unattended.

## 1. What was fixed today (all installed on the device)

| Change | File (repo) | Device sha | Backup of previous |
|---|---|---|---|
| Panel init: retry each failed DCS write 3x (20 ms apart). The first write on a cold boot (`0xff` page select) can return `-ETIME`; skipping it sends the other 340 writes to the wrong page, which gives a black panel with the backlight lit. Also contains the `bl_work` INIT-before-SKU-exit fix (display off/on hang, §5 of the earlier checkpoint). | `linux/sunstone-mods/panel_pwr_nt36523b/panel_pwr_nt36523b.c` | `82d6c43f` in `/usr/lib/modules/7.2.3-dirty/extra/` | `extra/panel_pwr_nt36523b.ko.a4f6d6f5` |
| CTP re-probe retries (5x, 2 s + 2 s) until an input named `hid-over-i2c 0603:6E0C` exists. A probe while the CTP is still booting reads a garbage report descriptor (`hid-generic ... unknown main item tag 0x0`). | `linux/rootfs/usr/local/bin/sunstone-display-up.sh` step 4b | `780b6905` | `/root/lab/sunstone-display-up.sh.de44` |
| Touch published as protocol-B multitouch (`sunstone-touchscreen`, mode 0) by default. Hyprland 0.56 delivers it as `wl_touch`, so taps work in the bar. Mode 4 (pen) only moved the cursor, because `onTabletTip` has no click emulation. | `linux/rootfs/usr/local/bin/sunstone-mt-fix.sh` | `c0094efb` | `/root/lab/sunstone-mt-fix.sh.87ba` |
| Notification card: swipe-to-dismiss attempt (**does not work yet**, §3) | `tools/omarchy-arm/shell/plugins/notifications/components/NotificationCard.qml` | `95783739` in `/usr/share/omarchy/shell/...` | `/root/lab/NotificationCard.qml.03db` (original) |
| Grok CLI 1.0.41: the native static aarch64 binary, installed without node or mise (§4) | `docs/lab/grok-install.sh` | binary `7c0b8c97...` at `/home/alarm/.local/bin/grok` | `/root/lab/grok.mise-stub` |

Also: `docs/lab/redisplay.sh` now stops `sunstone-mt-fix` *before* display-up, because its stop
path re-probes the CTP itself and would read the garbage descriptor again.

New diagnostic module, not loaded at boot: `linux/sunstone-mods/sunstone_vrf18_on/` (sha `caaa52f9`,
also in `/root/lab/`). It reports and enables VRF18 at the MT6359P addresses.

## 2. Findings worth keeping

* **The PMIC is an MT6359P** (`HWCID 0x5930`), so VRF18 is `0x1bac`/`0x1bb0`. The 16 Sep
  "write-protected" test used MT6359 addresses. On a cold boot VRF18 was **already on**
  (`CON0 0x0001 MON 0x0003`), so the rail is **not** the cold-boot problem.
* **Never read `/sys/kernel/debug/regmap/10024000.pwrap/registers`.** Walking the whole map over
  pwrap hung the tablet.
* **Touch only scans after a panel init that follows the CTP bind.** Re-binding the CTP while the
  panel is already up gives 0 IRQs on touch. The normal boot order (display-up with its CTP retry,
  then mt-fix, then the session, whose first commit prepares the panel) satisfies this.
* `rmmod sunstone_mt_fix` still hits the refcount underflow in `mt_fix_exit` every time, but it
  survived about 5 uses today. The live mode swap was `rmmod` + `insmod .../sunstone_mt_fix.ko mode=0`,
  and Hyprland hot-plugged the new device.
* Cold boot is not always cold: VRF18 was on in both cold boots checked today.

## 3. Open, in priority order

1. **Unattended cold-boot reliability is not proven.** Results of the two unattended cold boots:
   - 13:06: **stalled in userspace**. Plymouth-quit and cups timed out, the console never answered
     and the panel was never prepared, so a force-off was needed. The kernel log has the usual
     early `Internal error: Oops` (the `udevadm`/`uevent_store` one). Read `journalctl -b <id> -k`
     for boot `fda630f2...` if it is still in the journal, and check whether the oops wedged udev.
   - 13:25: desktop up (`init ... 1 retried`), but touch showed **0 IRQs** at first. It started
     working a few minutes later by itself, and it is not understood why.
   Next: several cold boots in a row, checking `retried`, the CTP attempt count, and a tap test
   early on each one.
2. **Swipe-to-dismiss notifications: the card does not move.** Tried a `DragHandler` (the
   full-card `MouseArea` takes the press first) and then manual tracking inside the `MouseArea`
   (`preventStealing`, scene-mapped `pressX`, `Translate` transform). Both show no movement.
   Next: read `/run/user/1000/quickshell/by-id/<newest>/log.log` for QML errors; confirm touch
   reaches the notifications layer at all (does a *tap* dismiss or run the action?); consider
   `TapHandler`/`DragHandler` with `grabPermissions` on the MouseArea's parent, or check whether
   the notifications layer has an input region for touch. Workarounds that work today: tap
   (runs the action, then dismisses), or `omarchy-shell n dismissAll` (`Super+Shift+,`).
   Don't send test notifications: plenty are already present.
3. **Grok on the tablet: installed, not signed in.** `sshd` is active and enabled on
   <lan-ip>:22; `/home/alarm/.ssh` does not exist, and the `alarm` password is unknown to me.
   The operator cancelled the choice between adding an SSH key, using a password, or copying the
   desktop's auth. Also undecided: root access for diagnostics (read-only sudo allowlist vs none
   vs full). Ask again before doing any of it; copying credentials needs explicit approval.
4. Display off/on test with the fixed panel module, then remove
   `/home/alarm/.local/state/omarchy/indicators/stay-awake`.
5. udevadm oops at about 18 s on every boot, p26 `fsck`, and the `mt_fix` rmmod use-after-free
   (carried over from the earlier checkpoint).
6. For the image: bake in `grok-install.sh` (or the binary), and decide whether the Omarchy
   `mise` stub pattern should be restored for other agents.

## 4. How the Grok binary was obtained

`@xai-official/grok` is a node wrapper whose optional dependency `@xai-official/grok-linux-arm64`
ships `bin/grok.br` (brotli) and unpacks it in postinstall. `grok-install.sh` downloads the pinned
1.0.41 tarball from registry.npmjs.org, checks it against npm's sha512 integrity, runs
`brotli -d`, checks the binary's sha256, and installs it to `~alarm/.local/bin/grok`, replacing the
153-byte `mise` stub. `grok --version` gives `grok 1.0.41 (4220f3b224a6)`. The host copy is in
`~/AI/_wifi-build2/grok-arm64/`.

## 5. Working notes

* Console: `ACM_DEV=/dev/ttyACM2 ACM_DUMP=~/AI/_wifi-build2/acm-last.txt
  TMPDIR=~/AI/_wifi-build2`. Each `push-fast.sh` takes about 100 s regardless of file
  size. The first `rsh` after a boot can be swallowed.
* The host kernel log (`journalctl -k | grep "usb 3-1"`) is the reliable way to tell whether the
  tablet rebooted (preloader `0e8d:2000`, then gadget `0525:a4a7`). The mtime of `/dev/ttyACM2`
  changes on every write, so it proves nothing.
* A silent console where writes take about 35 s means the tablet is hung; ask for a power-cycle.

Guardrails unchanged (see the earlier checkpoint). Boot and recovery partition writes still need
explicit approval, and none were made.
