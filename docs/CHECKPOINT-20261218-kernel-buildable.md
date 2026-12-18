# Checkpoint — 2026-12-18: the kernel is buildable from the repo, byte for byte

> **Standalone note:** `tools/build-kernel.sh` + `linux/kernel-29/0000-sunstone-base-v7.2.3.patch`
> (commits `2e397c1`, `a1128f2`). Nothing flashed. The tablet is unchanged.
>
> **Result:** with the toolchain the tablet's kernel names (GCC 16.1.0 + binutils
> 2.47), the repo builds an `Image` **byte-identical** to the one on p20 —
> sha256 `414f525f…`, 38,134,272 B — and to `_k20/build29/Image`. 1,458 of 1,460
> modules byte-identical; the two that differ are the two hand-rebuilt with 16.2.0
> (below). **This supersedes the "same size, not same bytes" verdict of the first
> draft of this file**, which was written from a scratch tree that was not the build tree.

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
| 0000 (from `_k20/src`) applies to a fresh v7.2.3 worktree | clean; **48 files byte-identical to `_k20/src`** |
| 0001–0004 on top of 0000 | each **fails to apply: already folded in** (the script now refuses to build if one does) |
| oldconfig vs `k29.config` | **zero symbol changes**; only `PAHOLE_VERSION` (131→132, a probe; BTF is off). `CC_VERSION_TEXT` now matches exactly: 16.1.0 |
| Full `build-kernel.sh patch,config,kernel,extra,tar` with GCC 16.1.0 | exit 0; `Image` 38,134,272 B; `extra/` = the tablet's four `.ko`; tar 1,460 files |
| **Rebuilt `Image` vs `_k20/build29/Image`** | **IDENTICAL — sha256 `414f525f2a4cdab6347b8b10e0ef4fd2d59ebdaca62bc34a77c05e4dd0d81775`, byte for byte** |
| **Rebuilt `Image` vs the kernel inside `boot-v2-AP-typec-k29-p20.img`** (p20's kernel, gunzipped from the boot image) | **IDENTICAL** |
| Modules vs the package's tar (`_k20/modules-…-dirty.tar` = PKGBUILD pin `b6862c96…`) | **1,458 of 1,460 `.ko` byte-identical**; all 1,456 in-tree modules + `panel_sunstone.ko` + `mc3416.ko` match |
| The two differing modules | `extra/goodix_fp_tee.ko` (tablet's: `GCC 16.2.0`), `extra/sunstone_battery.ko` (tablet's: `16.2.0` + `16.1.0` mixed) — the two the README records as hand-rebuilt on 2026-10-19/22 with the host's then-new GCC. Same size, same code; only the compiler banner differs. A clean 16.1.0 build is the consistent artefact. |

### The detour that mattered

The first `0000` (commit `2e397c1`) was made from `linux/upstream`, a scratch tree.
With the correct toolchain it rebuilt to the same size and version string as the
tablet's kernel but 17.5 MB different; the symbol table named the cause
(`panfrost_clk_put`, absent from the tablet's kernel). The real build tree is
`~/AI/_k20/src`: it has 48 modified files, the scratch tree's 7 panfrost edits were
never in it, and it has 20 files no patch carried (display pipeline, clocks,
`ltrf216a`, `core.c`, MIPI-DSI phy, soundcard). Diffing the wrong tree was the
error; `_k20/src` was the thing the kernel-29 README's "the patches are applied in
`_k20/src`" was pointing at all along.

### The toolchain, recovered

`/proc/version` on the tablet names it. The 16.1.0-1 cross package is in the Arch
Linux Archive; extracted under `/tmp` (not installed — the host stays on 16.2.0),
paired with the host's cross binutils 2.47 via `-B/usr/aarch64-linux-gnu/bin` and
the cross glibc via `--sysroot=/usr/aarch64-linux-gnu` (kconfig's `CC_CAN_LINK`
test needs `crt1.o`; the kernel itself is freestanding). Passed as
`CROSS_COMPILE=`. Recipe in `linux/kernel-29/README.md`.

## Two bugs the verifier caught in the new script (both fixed)

- `KVER` was derived from `CONFIG_LOCALVERSION` alone → `7.2.3-sunstone29`. But
  `CONFIG_LOCALVERSION_AUTO=y` on a patched tree makes the build report
  `-dirty`, which is the directory `modules_install` creates and the PKGBUILD's
  `_kver` names. The `tar` phase would have looked in a directory that never exists.
  `KVER()` now reads the build's `include/config/kernel.release`.
- `[[ -d .git ]]` rejected a `git worktree` (its `.git` is a file). Now `git rev-parse`.
  Also: `yes '' | make oldconfig` dies of SIGPIPE under `pipefail` (rc 141); `extra`
  now refuses without `Module.symvers` with the reason; the tar phase drops the
  `build` symlink `modules_install` leaves (a host path the package never had).

## Not done

- Nothing was flashed; the tablet still runs the October build. The byte-identical
  `Image` proves the repo *can* produce it, not that it has been re-flashed.
- `image/build-rootfs.sh`'s full rootfs build (hours) was not re-run after the
  manifest changes of today; the custom-phase loop was verified by executing its
  own lines (34/34), not by a chroot build. The rootfs layer is proven by the drift
  audit (packages, overlay hashes, pin), not by a rebuild.
- The stale DTS skeleton still sits in both scratch trees (gitignored); it is in
  neither the repo nor the patch.
- The modules tar's sha (`28159ae2…`) is not the PKGBUILD's pin (`b6862c96…`) for the
  two-module reason above; the pin is deliberately unchanged.
