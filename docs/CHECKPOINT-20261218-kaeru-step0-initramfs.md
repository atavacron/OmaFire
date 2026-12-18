# Checkpoint — 2026-12-18: kaeru entry, step 0 on the tablet, initramfs provisioning (gap 1 done)

> **Standalone note:** nothing flashed. The tablet is on Omarchy (`.122`, Hyprland up).
>
> Today: (1) the repo builds the tablet's kernel byte for byte
> (`CHECKPOINT-20261218-kernel-buildable.md`); (2) the **kaeru entry is now a script**
> (`tools/boot-fastboot.sh`) and **step 0 ran on the real tablet** — every installer gate
> green, nothing written; (3) **gap 1 is done**: a fresh clone provisions the initramfs
> from ALARM + Debian and builds an initramfs **byte-identical** to the repo tree's build.

## 1. Kaeru entry and step 0

**What was wrong.**
- `tools/boot-fastboot.sh` did not exist (the lab log names it; no file). The only
  documented entries were the volume keys — and on this unit **Vol Down + Power boots
  the RECOVERY partition**, not fastboot.
- The recovery partition (p21) is a **GrokOS tiny-stub image**, not TWRP: fetched p21 is
  header v3, kernel 12,628,662 gz = `Linux version 7.2.3-dirty … Sep 9 2026`,
  ramdisk 2,566,224 = README "GrokOS tiny stub ramdisk. /init is PID1 (static grok-init).
  No systemd. Reboot reverts to this state (escape hatch)". Its cmdline is `root=p24`.
  That shell (BusyBox, `~ #`) is what two early probes met. TWRP's `twrp_sunstone`
  fingerprint string is still in the image metadata; TWRP was overwritten by
  `fastboot flash recovery linux/boot.img` on 2026-09-05 (lab-log §19). The undo-kit
  image is **`recovery-grokos-stub.img`** (`943054ec…`, 48 MiB).
- **boot (p20) holds Omarchy v2-AQ**: header v2, kernel 13,117,592 B,
  `7.2.3-sunstone29-dirty` Oct 12 #29; partition sha `3f65c7bc…` (32 MiB; == on-disk
  `boot-v2-AQ-clkgroups-k29-p20.img` padded with zeros to the partition).

**The entry that works** (amonet-sunstone's boot-fastboot step, MIT — no exploit, no
payload, nothing written to any partition): a reboot passes through the MediaTek
preloader, which enumerates as **`0E8D:2000` for ~2 s**; sending it the 8 bytes
**`FACTFACT`** makes it jump to fastboot instead of LK. Measured: port found
09:33:59.506 → FACTFACT sent 09:33:59.565 → kaeru (`1949:06b0`) on the bus 09:34:03.
An earlier watcher that polled `lsusb` for `0e8d:0003` saw nothing — the preloader is
`0e8d:2000`; the handshake matches `0E8D` in the serial port's hwid, any PID.

**What was added.**
- `tools/boot-fastboot.sh` — arms the handshake, then `reboot -f` over `/dev/ttyACM0`
  (one open, one close), then watches for `1949:06b0`. Read-only entry.
- `installer/README.md` — step 1 is the script; "Do not use the volume keys"; Fire OS
  restore names `docs/lab/undo-kit/boot.img` (the saved boot backup is Omarchy's own
  if Omarchy was installed; `--restore-fireos` refuses it).
- `docs/lab/undo-kit/boot-omarchy-v2aq-k29.img` (`3f65c7bc…`, 32 MiB).

**Step 0 result — every installer gate green, nothing written:**

| var | value |
|---|---|
| `product` / `unlocked` / `is-userspace` | `sunstone` / `yes` / `no` (LK) |
| `version-bootloader` | `sunstone-bc5d1af-20240328063535-20240328070319` |
| `oem kaeru-version` | `kaeru v2.0.0-g0e8094e-dirty` |
| `max-download-size` | `0x8000000` (128 MiB) |
| `partition-size:boot` | `0x2000000` (32 MiB) |
| `partition-size:userdata` | `0xd66e45000` (57.9 GiB — the 64 GB model) |
| `partition-size:recovery` | `0x3000000` (48 MiB) |
| `fetch boot` | works — 32 MiB in 1.2 s, USB stable |
| `fetch recovery` | works — 1.8 s (bonus) |

Still unproven: kaeru's multi-chunk sparse `flash userdata` (the one unknown left in
`docs/IMAGE.md`). `fetch` is proven. The tablet was returned to Omarchy with
`fastboot reboot`.

## 2. Initramfs provisioning (gap 1 of 3) — DONE

**Problem.** The p20 initramfs is hand-assembled: only `init`, `etc/e2fsck.conf`,
`bin/sunstone-provision-p24` are tracked. `bin/busybox`, `sbin/{e2fsck,tune2fs,debugfs}`,
`usr/lib/*.so*`, `lib/ld-linux`, the applet symlinks and 8 firmware blobs are gitignored
→ a fresh clone dies in `build-initramfs.sh` (its own `is_a64` check).

**Provenance** (sha256 vs the tablet's own files, 2026-12-18):

| content | source | proof |
|---|---|---|
| `bin/busybox` (1,980,720 B) | Debian `busybox-static 1:1.38.0-3+b1` (snapshot.debian.org `20261001T000000Z`) | `f10ec6f1…` == initramfs; live `-b2` differs |
| `sbin/{e2fsck,tune2fs,debugfs}` + `usr/lib/{libe2p,libext2fs,libss,libcom_err}.so.2` | ALARM `e2fsprogs 1.47.4-1` (core) | e2fsck `48abcde5…` == tablet `/usr/sbin/e2fsck` (crosstool-NG gcc 15.2.1) |
| `usr/lib/{libblkid,libuuid}.so.1` | ALARM `util-linux-libs 2.42.4-1` (core) | identical to tablet |
| `usr/lib/libc.so.6`, `lib/ld-linux-aarch64.so.1` | ALARM `glibc 2.43+r22+g8362e8ce10b2-2` (core) | identical to tablet |
| `lib/firmware/*` (8 files) | device-provided (owner's Fire OS) | == tablet `/usr/lib/firmware`; listed in `firmware.sha256` |

**What is in the repo now.**
- `linux/initramfs/PROVENANCE.toml` — every fetched file: `source` (package path) →
  `dest` (initramfs path; the tree flattens multiarch), busybox's applet list. ALARM
  core for e2fsprogs/util-linux-libs/glibc (`repo = "core"`); Debian for busybox only
  (`version` = live `-b2`, `snapshot_version` = the exact `-b1`; `--snapshot` picks it).
- `linux/initramfs/firmware.sha256` — 8 vendor blobs; never committed (vendor).
- `tools/provision-initramfs.py` — **both paths**: ALARM (`<mirror>/aarch64/core/core.db`,
  an uncompressed tar of `<name>-<ver>/desc` → `%FILENAME%`/`%SHA256SUM%`, `.pkg.tar.xz`
  unpacked with tarfile, package sha verified) and Debian (Packages.gz → `.deb` → `ar x`
  + tar). `--snapshot`, `--firmware DIR` (verifies sha), `--check`, idempotent; creates
  applet symlinks and `dev/proc/sys/tmp`.
- `.gitignore` — whitelists `PROVENANCE.toml` and `firmware.sha256`.
- `tools/build-initramfs.sh` — does not pack the manifests; timestamp =
  `SOURCE_DATE_EPOCH`, else HEAD commit time, else newest mtime (so a plain run is
  deterministic across clones of the same commit).

**Proof (2026-12-18, fresh clone):**
- `git clone` → `provision-initramfs.py --snapshot --firmware docs/lab/firmware` →
  12/12 declared files + 8/8 firmware verified; `--check` green.
- All 12 files byte-identical to the tree's (busybox, e2fsck/tune2fs/debugfs, 8 libs).
- `build-initramfs.sh` from the fresh clone vs the tree: **identical** —
  4,148,819 B; the sha follows the HEAD commit time (`81447c30…` at `a1aac10`,
  `b37a37c7…` at `aae6aa8`) — with no env; `SOURCE_DATE_EPOCH` overrides.
- vs the flashed image: the boot image on the tablet (and `linux/initramfs-25.cpio.gz`,
  `24cd5417…`, 4,153,691 B) differs **only in `init`** (10,785 vs 11,882 B — the tree is
  ahead: commit `1d4d7c8`, Oct 19, nodelalloc mount + checked handoff). Everything else
  is identical. A new boot image from the tree is expected to carry the newer init;
  the flashed image is the earlier one.

**Lessons learned (in the manifest comments).** ALARM merged `/usr`: e2fsprogs binaries
are `usr/bin/*` (not sbin); the libs are `usr/lib/*.so.N`; `glibc` carries
`usr/lib/ld-linux-aarch64.so.1`; `core.db` from tuna is an **uncompressed tar** (not
the `%NAME%` text format — parse `<name>-<ver>/desc`); `mirror.archlinuxarm.org` is
http-only → use `https://mirrors.tuna.tsinghua.edu.cn/archlinuxarm`.

## 3. Gaps 2 and 3 — done

**gap 2 — `mk-boot-v2.py` from-scratch.** `--from` is optional. With `--kernel`
(Image.gz) and `--ramdisk` (gzip cpio) and no `--from`, the script uses the p20
defaults: `P20_CMDLINE` (412 B, the exact text from the AQ image) and
`P20_OS_VERSION = 0x16000194`; `--dtb` as before.
Proof: `--kernel ~/AI/_k20/k29-Image.gz --ramdisk linux/initramfs-25.cpio.gz
--dtb linux/dtb-out/AQ-clkgroups-k29.dtb` → 17,371,136 B, sha256 `1914797476daa267…`
— **byte-identical** to `boot-v2-AQ-clkgroups-k29-p20.img` (what is in the tablet's
boot partition, the image `docs/IMAGE.md` names).

**gap 3 — the LK DT check is opt-in.** `lk-dt-check.py` needs inputs that are device
artefacts, not in the repo: the p10 dtbo (`docs/lab/dtb/work/p10-touch3.img`), LK's
`lk_main_dtb`, and `ufdt_apply` (built from `tools/libufdt`, docs/DTB-PORT.md).
`mk-boot-v2.py` runs it when they exist and otherwise prints the missing list and
writes the image anyway. Proof: a fresh clone (no artefacts) → the note names the
three missing inputs → output still `1914797476daa…` byte-identical.

**What a fresh clone can do now.** provision + build the initramfs (gap 1); build
the kernel (`build-kernel.sh`, toolchain 16.1.0 recipe); build the DTB; pack the
boot image from scratch (gap 2). One caveat: the tree's `init` is newer than the
flashed image's (10,785 → 11,882 B, `1d4d7c8`), so a boot image built from the
current tree differs from `v2-AQ` in `init` only — expected; `v2-AQ` reproduces
byte-for-byte when the inputs are `initramfs-25.cpio.gz` + the k29 Image.gz.

## 4. What is next

- **First real flash** — the only thing left: `installer/install.sh` on kaeru
  (all its gates proven in step 0; the one untested piece is the multi-chunk sparse
  `flash userdata`).
- Optional: make `tools/build-sunstone-dtb.sh`'s KSRC default work from a clone
  (it wants a v7.2.3 tree; `build-kernel.sh fetch` provides it).

## 5. State

- Commits since `9a1ac9b` (boot-fastboot.sh): `1319315` … `037661c` (WIP series),
  `ec51343`, `c8ce8ba` (this checkpoint), `f9025c0`, `647e6f6` (ALARM path),
  `b940f48`, `a85174a`, `4706b97`, `186c408`, `a1aac10`.
- Private Gitea (`Fire-Tablet-Omarchy`): 19 commits ahead — user to push. OmaFire
  (public): at `b36b9ce` (boot-fastboot release); initramfs work **not released yet**.
- Tablet: Omarchy on `.122`, Hyprland up; nothing flashed; `boot-fastboot.sh` works.
