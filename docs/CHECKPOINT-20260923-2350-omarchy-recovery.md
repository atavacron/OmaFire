# CHECKPOINT — 2026-09-24 03:50 UTC — Omarchy desktop bring-up: recovery shell, then silent reboot

## Scope
Project-only work in `.`. No files on the tablet were changed and no
partition was written during this checkpoint.

## Last confirmed tablet state
- Recovery boot answered on `/dev/ttyACM0` at 23:28:48 local.
- Device-side identity: `Linux 7.2.3-dirty`, `PID 1 = /bin/grok-init`, rootfs `rootfs` on `/`.
- Recovery saw eMMC partitions including `mmcblk0p26` (53.6 GiB), but did not hand off to the
  Arch/Omarchy rootfs. Recovery repeatedly emitted `wpa_supplicant: not found` and `ntpd: not found`;
  those messages are userland noise, not proof of a display or compositor failure.
- The recovery shell was later blocked by a long/bad probe. Per the project's established recovery
  rule, the safe recovery is a physical power-cycle, not a shell `reboot` or `poweroff`.

## Later host-side observations
- At 23:41:20 the `0525:a4a7` gadget disconnected.
- The MediaTek preloader appeared at 23:41:23, disappeared, reappeared at 23:41:35, then the
  `0525:a4a7` gadget returned at 23:41:57.
- A bounded `wait-shell.sh 5` run returned `TIMEOUT: no shell within 5m` after that cycle.
- The host still enumerated `0525:a4a7` and `/dev/ttyACM0`; ADB and fastboot listed no device.
- Echoing sentinel probes and bounded serial reads produced no shell response. A 115200-baud probe
  was also bounded; the host later remained at 9600 in `stty`, which is not evidence of the tablet's
  live getty state.

## Known-good target
Project checkpoints record the p20 Arch/Omarchy path as: kernel `7.2.3-dirty`, systemd PID 1,
`/dev/mmcblk0p26` mounted read-write, serial getty on `ttyGS0`, Panfrost GPU on `/dev/dri`, and the
runtime labwc trial path (`WLR_RENDERER=pixman`, `WLR_BACKENDS=drm,libinput`,
`WLR_NO_HARDWARE_CURSORS=1`) after the panel module is loaded. GPU smoke evidence
(`Mali-G57 MC2 (Panfrost)`, `GLES2_SMOKE: PASS`) predates this recovery cycle and is not proof of
the current boot.

## Blocker
The current tablet state is `gadget_present + shell_unavailable`; it is not safe to infer whether the
latest boot is p20, recovery, or a stalled userspace without a shell or a screen observation. No
desktop/compositor command can be issued safely until that ambiguity is resolved.

## Next reversible action
Have the operator observe the tablet after a normal power-cycle with USB connected and **without**
holding Volume Down. Record one screen state: Arch/Omarchy console, recovery screen, Fire OS/logo, or
black. Do not flash, format, repair, or issue a shell reboot. If the screen is recovery, use its normal
system-restart path; do not select a write/flash option. The desktop trial remains pending until the
p20 Arch shell answers.
