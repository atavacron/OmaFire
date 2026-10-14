# Checkpoint — 2026-10-14 (project paused)

Fire Max 11 "sunstone" → Linux/Omarchy port. Resume entry point. This checkpoint records a
clean, paused state: nothing is mid-flight, the tablet is idle, and the fingerprint work is
parked with a clear next step.

## One-line state

**p20 = v2-AQ (`1914797476daa267`, kernel #29): p26 mounted `nodelalloc` (copy-corruption fix)
+ USB-C port as a 5 V sink (HUSB311) + all three OP-TEE REE clock groups answered
(gcpu/ecc/spi_fpr). Boots to the Omarchy desktop (Hyprland/uwsm as `alarm`) in ~20-40 s.**
System TTS (speech-dispatcher + Piper) live. Fingerprint sensor detected and initialised through
OP-TEE; capture path open (authenticate arms the sensor); no libfprint driver yet.

Tablet idle as left: sensor powered off (`power=0 irq=0`), no lab processes running. Nothing was
flashed beyond the v2-AP→v2-AQ step earlier. Clock runs in UTC.

## Reach / remotes

- SSH: `ssh sunstone` (alarm), `ssh sunstone-root`. Claude Code installed on the tablet too.
- Pushes → local Gitea `http://gitea.invalid:30008` (user user): main repo `origin` →
  Fire-Tablet-Omarchy (branch `main`); fork `tools/omarchy-arm` remote `gitea` → omarchy-arm
  (default branch `sunstone-touch-notifications`, also `arm64`). GitHub `origin` is read-only upstream.
- **Token lives in the remote URLs — do not print it; keep push commands plain** (the auto-mode
  classifier blocks token-masking commands as "Credential Exploration").

## Guardrails (carried forward — read before touching the device)

- Writes to boot (p20)/recovery need explicit operator approval each time.
- Never `pkill -f` a pattern that also matches the SSH command line (killed the session twice).
- Never `pacman -Sdd`. Never read `/sys/kernel/debug/regmap/10024000.pwrap/registers` (hangs the tablet).
- Never add static DT nodes for ATF/OP-TEE/SSPM memory regions (LK owns those).
- Fire OS TAs are proprietary Amazon files — not in git, not for redistribution.
- Build packages in tmpfs (`BUILDDIR=/tmp/mkpkg`); kernel-module packages `_build=N makepkg`.
- Flash recipe: hash-check staged image, `dd ... conv=fsync`, drop_caches, sha256 readback with
  `iflag=direct` of pages 4239-4241, `systemctl reboot`.

## Boot-image lineage / fallbacks

v2-AK (e2308c92, #25) → v2-AM (4c6f0291, #27, OP-TEE/fingerprint DT) → v2-AN (677b61d5,
+nodelalloc initramfs-25) → v2-AO (#28 TCPC built-in — **ROLLED BACK**, broke the mtu3 gadget) →
v2-AP (02dc6b56, #29, TCPC as module) → **v2-AQ (`1914797476daa267`, current p20, +gcpu/ecc clock
groups)**. Fallbacks in `/root/lab/`: boot-v2AP.img, boot-v2AN.img, boot-v2AM.img, boot-v2AK.img.
`linux-sunstone2{7,8,9}-modules` all installed (#29 tar sha f9f2bd007d98). Kernel dirs
`linux/kernel-2{7,8,9}/` each carry patches 0001 (mtk-smi IOMMU SMC), 0002 (vcodec VSI),
0003 (REE clock ctrl); #28/#29 add 0004 (tcpci CC re-read).

## Fingerprint — where it stands (primary parked thread)

Goodix GF3626ZS1 (Milan) in the power key, behind OP-TEE 3.14. Reference: `docs/FINGERPRINT.md`.
Plumbing is **complete**:
- Kernel answers the MediaTek REE clock-control RPC (0x10) — `drivers/tee/optee/clk_ctrl.c`,
  patch 0003; DT `/firmware/optee` exposes `spi_fpr`/`gcpu`/`ecc` clock groups + a `fingerprint`
  node (in `linux/arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dts` — the file
  `tools/build-sunstone-dtb.sh` uses, **not** the `_k20/src` copy).
- `/dev/goodix_fp` driver `linux/sunstone-mods/goodix_fp_tee/` (power pio 113, reset pio 117
  active-low, IRQ pio 9 rising).
- Fire OS TAs packaged: `packaging/fireos-optee-tas` (9 TAs in `/usr/lib/optee_armtz`); Goodix TA
  UUID `<uuid>`.
- Omarchy: `omarchy-hw-fingerprint` reports the TEE reader once `/dev/goodix_fp` exists AND a
  libfprint driver installs `/usr/share/libfprint/goodix-tee.ready` (omarchy-arm 202389d4).

Capture protocol (tools `gf-cmd.c`, `gf-enroll.c`), full session all status 0:
DETECT(1000)/INIT(1001)/INIT_FINISHED(1005)/SET_ACTIVE_GROUP(1014, group 0 at 0x60)/
{PRE_ENROLL(1006)+ENROLL(1007) | AUTHENTICATE(1010)}/IRQ(1016).
- **ENROLL does NOT arm the sensor** — needs a gatekeeper-signed 69-byte hw_auth_token at enroll
  buf 0x6a (challenge from PRE_ENROLL at 0x60). No gatekeeper here → blocked.
- **AUTHENTICATE (0x78 B, no HAT) DOES arm it**: a real touch → IRQ reply event mask (buf+0x60)=0x2,
  continuation (buf+0x4ff9c)=2. IRQ input set before the call: 0x4fd65=0x2000000, 0x4fd94=0x200,
  0x4ff9c=1. Polling IRQ without a real hardware interrupt reports nothing.

**Next step (resume here):** under authenticate, decode the per-touch IRQ event sequence
(finger-down / image / match / matched-id); find a HAT-free enroll path (candidate
GF_CMD_TEST_UNTRUSTED_ENROLL); then write the libfprint driver + install the `.ready` marker so
fprintd/PAM and `omarchy-setup-security-fingerprint` work.

NOTE: deep decompilation of the enroll/HAT flow repeatedly tripped a safety classifier earlier;
empirical TA testing proceeded under Opus 4.8. `rz-ghidra` 0.8.0 is set up on the desktop.

## Other open threads

- **USB-C stage 2**: VBUS source via RT9467 OTG boost → host mode + role switch. Port controller
  HUSB311 (VID 0x2e99 PID 0x0311) at 0x4e on i2c4, ALERT on GPIO0. `CONFIG_TYPEC_RT1711H=m` so it
  loads after mtu3 (built-in `=y` broke the gadget — that was the v2-AO rollback).
- **p26 extent conversion** (durable fix, then drop `nodelalloc`): offline from a p21 rescue shell,
  `tune2fs -O extent` + `e2fsck -E bmap2extent`. Root `/dev/mmcblk0p26` is ext4 without extents;
  on kernel 7.2.3 SEEK_DATA misses delalloc data behind a hole, so cp/bsdtar/rsync zero fresh
  sparse files until writeback. Reproducer `/root/lab/holes.py`.
- Verify `squeekboard-sunstone` and `gst-v4l2codecs-sunstone` built on p26 *before* the nodelalloc
  fix (may contain zeroed ranges).
- Suspend/resume (roadmap row 7).
- Battery: coulomb counting (FGADC), real charger driver, charge policy.

## Housekeeping / pre-existing (left alone)

- Uncommitted before this session: `linux/sunstone-mods/sunstone_ptwalk/sunstone_ptwalk.c` (M),
  untracked `linux/dtb-out/AL-vdec-k26.kernel-view.dts`.
- Fire OS lives on p25 (`super`); backups in `docs/lab/undo-kit/` and
  `backup/sunstone-20260910/userdata-p26.raw`.
- Memory files up to date: fingerprint-port, sunstone-port-state, p26-ext4-seek-data-bug,
  gitea-remotes, porting-framing.

## Last commits

```
2d53e5e Fingerprint: authenticate arms the sensor (enroll needs a HAT); gf-enroll tool
bf56936 v2-AQ flashed: all three REE clock groups answered (gcpu, ecc, spi_fpr)
cb9bfca Fingerprint plumbing: gcpu/ecc REE clock groups (v2-AQ staged), Fire OS TAs packaged
5950b62 Fingerprint: touches raise interrupts; SET_ACTIVE_GROUP and PRE_ENROLL work
a321653 Fingerprint: ENROLL accepted after init; gf-cmd waits for sensor interrupts
```
