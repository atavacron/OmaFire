# Handoff — host ACM + isolation runner speedup (no flash)

**Time:** 2026-09-07 20:19 ET  
**Flash:** none. Do not re-flash `d0f42fd1…`.

## ACM

- Rule: `linux/udev/99-sunstone-acm.rules` → `/etc/udev/rules.d/99-sunstone-acm.rules` (`0525:a4a7` and `18d1:*` `ttyACM*` **0666**).
- Installer: `./linux/host-acm-udev.sh` (pkexec).
- Live `ttyACM0` after trigger: `crw-rw-rw-` root:uucp.
- Capture: `./linux/acm-getty-capture.sh` uses `newgrp uucp` if this login lacks the group. Dry-run opened the node (`open_ok` / `NO_BYTES` on twrpacm — no isolation getty).

## Isolation runner

`linux/iso-ourkern-twrpkms.sh`:

- On `0525:` capture ACM, leave watch on PROOF or `/dev/ttyACM0` (do not sit out 90s).
- Restore twrpacm then **`fastboot reboot recovery`** + `pull-cache-kmsg.sh`. Stay twrpacm. Skip extra Fire OS lap.
- Still recovery-only. Still Fire OS fallback after the isolation flash (boot-slot check).

**TDD:** `OurkernTwrpKms` 5 tests OK.

**Next unique:** still Owner pick (0025 printk, or Panfrost OF fixup). Not a re-flash of 0024.
