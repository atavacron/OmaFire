# Checkpoint — 2026-12-18: the kaeru entry, step 0 on the tablet, initramfs provisioning (in progress)

> **Standalone note:** nothing flashed. The tablet is on Omarchy (`.122`, Hyprland up).
>
> Today in three parts: (1) the repo builds the tablet's kernel byte for byte
> (`CHECKPOINT-20261218-kernel-buildable.md`); (2) the **kaeru entry is now a script**
> (`tools/boot-fastboot.sh`) and **step 0 ran on the real tablet** — every installer gate
> green, nothing written; (3) **initramfs provisioning** started (gap 1 of 3): the
> provenance is established and proven, the ALARM fetch path is the next edit.

## 1. Kaeru entry and step 0

**What was wrong.**
- `tools/boot-fastboot.sh` did not exist (the lab log names it; no file). The only
  documented entries were the volume keys — and on this unit **Vol Down + Power boots
  the RECOVERY partition**, not fastboot.
- The recovery partition (p21) is a **GrokOS tiny-stub image**, not TWRP: fetched p21 is
  header v3, kernel 12,628,662 gz = `Linux version 7.2.3-dirty … Sep 9 2026` (build #7),
  ramdisk 2,566,224 = README "GrokOS tiny stub ramdisk. /init is PID1 (static grok-init).
  No systemd. Reboot reverts to this state (escape hatch)". Its cmdline is `root=p24`.
  That shell (BusyBox, `~ #`) is what two early probes met and briefly took for a
  second OS. TWRP's `twrp_sunstone` fingerprint string is still in the image metadata;
  TWRP was overwritten by `fastboot flash recovery linux/boot.img` on 2026-09-05
  (lab-log §19). **A `recovery-twrp-3.7.1.img` saved at step 0 was misnamed** —
  renamed `recovery-grokos-stub.img`.
- **boot (p20) holds Omarchy v2-AQ**: header v2, kernel 13,117,592 B,
  `7.2.3-sunstone29-dirty` Oct 12 #29; partition sha `3f65c7bc…` (32 MiB).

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
- `docs/lab/undo-kit/boot-omarchy-v2aq-k29.img` (`3f65c7bc…`, 32 MiB) and
  `recovery-grokos-stub.img` (`943054ec…`, 48 MiB) — fetched from the tablet.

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

## 2. Initramfs provisioning (gap 1 of 3) — in progress

**Problem.** The p20 initramfs is hand-assembled: only `init`, `etc/e2fsck.conf`,
`bin/sunstone-provision-p24` are tracked. `bin/busybox`, `sbin/{e2fsck,tune2fs,debugfs}`,
`usr/lib/*.so*`, `lib/ld-linux`, the applet symlinks and 8 firmware blobs are gitignored
→ a fresh clone dies in `build-initramfs.sh` (its own `is_a64` check).

**Provenance established** (sha256 vs the tablet's own files, 2026-12-18):

| content | source | proof |
|---|---|---|
| `bin/busybox` (1,980,720 B) | Debian `busybox-static 1:1.38.0-3+b1` (snapshot.debian.org `20261001T000000Z`) | `f10ec6f1…` == initramfs; live `-b2` differs |
| `sbin/{e2fsck,tune2fs,debugfs}` + `usr/lib/{libe2p,libext2fs,libss,libcom_err}.so.2` | ALARM `e2fsprogs 1.47.4-1` | e2fsck `48abcde5…` == tablet `/usr/sbin/e2fsck` (crosstool-NG gcc 15.2.1) |
| `usr/lib/{libblkid,libuuid}.so.1` | ALARM `util-linux-libs 2.42.4-1` | identical to tablet |
| `usr/lib/libc.so.6`, `lib/ld-linux-aarch64.so.1` | ALARM `glibc 2.43+r22+g8362e8ce10b2-2` | identical to tablet |
| `lib/firmware/*` (8 files) | device-provided (owner's Fire OS) | == tablet `/usr/lib/firmware`; listed in `firmware.sha256` |

**What was added.**
- `linux/initramfs/PROVENANCE.toml` — every fetched file: `source` (package path) →
  `dest` (initramfs path; the tree flattens multiarch), plus busybox's applet list.
  ALARM core for e2fsprogs/util-linux-libs/glibc; Debian for busybox only.
- `linux/initramfs/firmware.sha256` — 8 vendor blobs; never committed (vendor).
- `tools/provision-initramfs.py` — fetches, extracts (`ar x` + tar for .deb), copies
  source→dest; `--snapshot` (Debian pin), `--firmware DIR` (verifies sha), `--check`,
  idempotent; creates applet symlinks and `dev/proc/sys/tmp`.
- `.gitignore` — whitelists `PROVENANCE.toml` and `firmware.sha256`.

**Proven so far.**
- Fresh clone: manifests present, busybox absent; `--check` reports 12 declared files
  missing + 8 firmware missing.
- Debian path: 12/12 fetched from `deb.debian.org` (live forky) — the binaries are
  rebuilt, not byte-identical (sizes differ ~200 B), and three path lessons are now in
  the manifest: busybox is `/usr/bin/busybox`, e2fsprogs is `/usr/sbin/*`, libe2p/
  libext2fs are in `libext2fs2t64`.
- `--snapshot` fetched `busybox-static 1:1.38.0-3+b1` → **byte-identical** to the
  initramfs's busybox.
- `--firmware docs/lab/firmware`: 8/8 copied + verified; `--check` fully green.
- A build from the provisioned clone differed from the tree's build only in the
  rebuilt binaries and the four empty dirs (`dev proc sys tmp` — git cannot track
  empty dirs; the provisioner now creates them). Not yet re-run after the ALARM
  rewrite.

**Next edits (the resume point).**
1. Add the **ALARM source path** to `provision-initramfs.py` for `repo = "alarm"`:
   - db: `https://mirrors.tuna.tsinghua.edu.cn/archlinuxarm/aarch64/core/core.db`
     (`mirror.archlinuxarm.org` is http-only; tuna answers 200 over https) — it is an
     **uncompressed tar** of `<name>-<ver>/desc`; read `%VERSION%` and `%FILENAME%`,
     fetch `<mirror>/aarch64/core/<filename>` (200 confirmed for glibc), unpack the
     `*.pkg.tar.xz` (tar), copy `source` → `dest`.
2. From a fresh clone: provision (ALARM 3 pkgs + Debian busybox `--snapshot` +
   `--firmware`) → `tools/build-initramfs.sh` → compare to the tree's build:
   **expect byte-identical** (every file now proven identical, the packer deterministic).
3. Commit (squash the `WIP:` commits into one message).

## 3. After gap 1

- **gap 2** — `mk-boot-v2.py` from-scratch mode: write the v2 header itself instead of
  `--from` an existing image (removes the proprietary template).
- **gap 3** — dtbo LK check: opt-in + documented (or commit the 2 MiB reference).
- Then a fresh clone can produce a flashable `boot.img`; first real flash (only sparse
  `flash userdata` unproven).

## 4. State

- Commits since `9a1ac9b` (boot-fastboot.sh): `1319315` (provenance + provisioner),
  `74bd343`, `a938555`, `51195c3`, `c2e673a`, `89ac3d4`, `e0efc01`, `c6849be`,
  `037661c` — all `WIP:` (needed so a fresh clone has the tooling to test).
  This checkpoint commit also lands the uncommitted ALARM rewrite of `PROVENANCE.toml`.
- Private Gitea (`Fire-Tablet-Omarchy`): **10 commits behind** — user to push.
  OmaFire (public): at `b36b9ce` (the boot-fastboot release); the initramfs work is
  **not yet released**.
- Tablet: Omarchy on `.122`, Hyprland up; nothing flashed; `boot-fastboot.sh` works.
