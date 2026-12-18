# Checkpoint — 2026-12-18: the kernel is buildable from the repo

> **Standalone note:** `tools/build-kernel.sh` + `linux/kernel-29/0000-sunstone-base-v7.2.3.patch`
> (commit `2e397c1`). Nothing flashed. The tablet is unchanged.

## What was wrong

The drift audit of the same day (SSH at .122) showed the **rootfs** layer reproduces
from the repo, and then asked the same question of the **kernel**: the live build
tree (`linux/upstream`, gitignored, `v7.2.3` + uncommitted edits) had 38 modified or
added files; the repo's patch stack touched 25. **Eighteen files were in no patch**:
the three `drivers/firmware/` sunstone drivers (kmsg-cache, LED, splash) and their
Makefile line, `lvts_thermal.c`, `mtu3.h`, and the MT8188 clock, panfrost, PMIC and
eMMC/WiFi fixes. A clone could not build the kernel the tablet boots.

## What was done

- `0000-sunstone-base-v7.2.3.patch` = `git diff v7.2.3` of the live tree, 27 files,
  standard `a/ b/` prefixes (the tree has `diff.noprefix=true`, which is why an
  earlier header parse saw nothing), build litter excluded, and **without** the
  stale in-tree DTS skeleton (a 251-line Sep 26 "skeleton for a mainline port"; the
  real board file is `linux/arch/.../mt8188-amazon-sunstone.dts`, compiled by
  `tools/build-sunstone-dtb.sh`, packed by `tools/mk-boot-v2.py` — the Image carries
  no DTB).
- `tools/build-kernel.sh`: fetch v7.2.3 → apply 0000–0004 in order (refuses a dirty
  tree) → `k29.config` → Image + modules → the four shipped out-of-tree drivers →
  the modules tar the PKGBUILD consumes.

## Proof

| Check | Result |
|---|---|
| 0000 applies to a fresh v7.2.3 worktree | clean; 27 files **byte-identical** to the live tree |
| 0004 shares `tcpci_rt1711h.c` with 0000 | its hunks ride on 0000's version; `rt1711h_cc_kick_work` lands exactly once |
| oldconfig vs `k29.config` | **zero symbol changes**; only `CC_VERSION_TEXT`/`GCC_VERSION`/`PAHOLE_VERSION` move |
| Full `build-kernel.sh patch,config,kernel,extra,tar` | exit 0; `Image` 38,134,272 B; `extra/` = the tablet's four `.ko`; tar 1,850 entries |
| Rebuilt `Image` vs the one in `boot-v2-AP-typec-k29-p20.img` (what p20 runs) | **same size to the byte**; same version string in every field except the compiler |
| Ad-hoc verification of the script | 38/38 (real patch+config phases on a pristine worktree) |

The binaries are not byte-identical (25.8 MB of 38 MB differ) and cannot be on this
host: the original was built with **GCC 16.1.0**, this host has **16.2.0** only
(`/usr/lib/gcc/aarch64-linux-gnu/16.2.0`). Same source (proven), same config (proven),
same build identity (`builder@buildhost`, `#1 … Mon Oct 12 03:00:00 EDT 2026`),
same binutils 2.47 — the delta is the compiler point release. The modules tar's sha
(`23e147d0…`) therefore differs from the PKGBUILD's pinned `b6862c96…` for the same
reason; **the pin is not changed**: it is the package the tablet runs. A 16.1.0 host
reproduces it.

## Two bugs the verifier caught in the new script (both fixed in `2e397c1`)

- `KVER` was derived from `CONFIG_LOCALVERSION` alone → `7.2.3-sunstone29`. But
  `CONFIG_LOCALVERSION_AUTO=y` on a patched tree makes the build report
  `-dirty`, which is the directory `modules_install` creates and the PKGBUILD's
  `_kver` names. The `tar` phase would have looked in a directory that never exists.
  `KVER()` now reads the build's `include/config/kernel.release`.
- `[[ -d .git ]]` rejected a `git worktree` (its `.git` is a file). Now `git rev-parse`.
  Also: `yes '' | make oldconfig` dies of SIGPIPE under `pipefail` (rc 141).

## Not done

- The full build was run on a **16.2.0** host; a byte-identical `Image` needs the
  16.1.0 cross toolchain (not installed). Nothing was flashed; the tablet still runs
  the October 16.1.0 build, which the pin keeps.
- `image/build-rootfs.sh`'s full rootfs build (hours) was not re-run after the
  manifest changes of today; the custom-phase loop was verified by executing its own
  lines (34/34), not by a chroot build.
- The stale DTS skeleton still sits in `linux/upstream` (gitignored); it is not in the
  repo and not in the patch.
