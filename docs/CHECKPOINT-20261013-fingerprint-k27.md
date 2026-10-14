# Checkpoint — 2026-10-13 evening (text to speech; fingerprint sensor detected on kernel #27)

Resume card. **p20 = v2-AN** (`677b61d5…`, 4241 pages, flashed 2026-10-14) = v2-AM (kernel #27,
same DT) + initramfs-25, which mounts p26 with **`nodelalloc`** (the p26 copy-corruption fix,
below). Fallbacks in `/root/lab`: `boot-v2AM.img` (`4c6f0291…`, kernel #27, initramfs-24),
`boot-v2AK.img` (`e2308c92…`, kernel #25). Earlier today:
`docs/CHECKPOINT-20261013-fingerprint-optee.md` (OP-TEE up by lab module, fingerprint stack mapped,
p26 ext4 bug). Fingerprint reference: **`docs/FINGERPRINT.md`**. Kernel: `linux/kernel-27/README.md`.

## State of the tablet

* Boots v2-AM to the Omarchy desktop in ~30 s (Hyprland in alarm's tty1 session through uwsm; no
  failed units). Kernel `7.2.3-sunstone27-dirty`, modules `linux-sunstone27-modules` 7.2.3-1
  (#25's package stays installed for the fallback).
* `/dev/tee0` from the DT (`/firmware/optee`), "optee firmware:optee: 1 REE clock group(s)";
  stock `tee-supplicant` (optee-client 3.14.0-1) running; the nine Fire OS TAs in
  `/usr/lib/optee_armtz`.
* `goodix_fp_tee` loads from the DT alias: `/dev/goodix_fp`, IRQ 25, sensor powered off until
  asked. No lab modules are needed any more (`sunstone_optee_live`, `sunstone_fp_live`,
  `sunstone_spiclk_live` and the lab tee-supplicant are retired; their .ko files stay in
  `/root/lab`).
* Lab tools on the tablet: `/root/lab/gf-cmd` (one TA command, `--power` to power and reset the
  sensor first), `/root/lab/gf-test.py` (power, reset, IRQ count).
* Text to speech: speech-dispatcher 0.12.1 + espeak-ng 1.52 + `piper-tts-sunstone` pkgrel 6 and
  `piper-voice-en-us-lessac-medium`; `~/.config/speech-dispatcher/speechd.conf` makes Piper the
  default; Chromium has `--enable-speech-dispatcher` (applies at its next start).

## Done today (evening)

1. **Text to speech** (commit `64292d4`): system-wide through speech-dispatcher with the Piper
   lessac voice for every app, espeak-ng fallback, ~0.7 s to first audio, one Piper process per
   message (`GenericMaxChunkLength`), client rate → `--length_scale`. A voice menu
   (Setup > Voice, LibriTTS-R speakers, downloads) was built and then **rolled back** at the
   operator's request: one default voice only. Fire OS's TTS was IVONA, CPU software; there is no
   speech hardware.
2. **Goodix TA session** (`9b6807e`): optee-client installed, TAs copied; `tools/optee-ta-open.c`
   opens the fingerprint TA (`8aaaf200-…`) and six others.
3. **`/dev/goodix_fp`** (`3d83654`): `linux/sunstone-mods/goodix_fp_tee` (power pio 113, reset pio
   117 active low, IRQ pio 9 rising, Goodix GF_IOC_* numbers, IRQ events via read()/poll()). A reset
   gives 4 IRQs; a powered, un-initialized sensor pulses ~50 IRQ/s.
4. **Sensor detected** (`d185de5`, `27a5ba0`, `5c6af4d`): the TA answered
   `GF_ERROR_SENSOR_NOT_AVAILABLE` until the secure world's **OP-TEE RPC 0x10 (MediaTek REE clock
   control, group `spi_fpr` = `CLK_INFRA_AO_SPI4`)** was answered. Kernel #27 (patch 0003,
   `drivers/tee/optee/clk_ctrl.c`) answers it with clock groups from the OP-TEE DT node's
   children; v2-AM adds `/firmware/optee { spi_fpr }` and the `fingerprint` node. On v2-AM,
   `GF_CMD_DETECT_SENSOR` returns 0 with the stock supplicant: chip type 0x2b = **GF3626ZS1**,
   series 1 = Milan.

## Open / next

* **Fingerprint, in order:**
  1. DT: the `gcpu` (`CLK_INFRA_AO_GCPU`, `_GCPU_66M_BCLK`, `_GCPU_133M_BCLK`) and `ecc`
     (`CLK_TOP_ECC`, `CLK_INFRA_AO_ECC_66M_HCLK`) clock groups; the secure world already asks
     for `gcpu` ("unknown group" in dmesg). DT-only; next boot image.
  2. Init sequence in one TA session: DETECT_SENSOR (1000, 544 B, byte 0x218 = retry count) →
     INIT (1001, 0x158 B; cached OTP blob at 0x8c, length at 0x14c) → INIT_FINISHED (1005,
     100 B). `tools/gf-cmd.c` runs one command per session; extend it to sequences.
  3. Enroll / verify loop (IRQ → GF_CMD_IRQ 1016 → progress / match), enumerate, remove. The
     Milan HAL functions are decompiled with rz-ghidra (installed on the desktop) from
     `work-super/fp/lib64/libgf_hal.so`; the decompiled set was in the session scratchpad and
     must be regenerated (`rizin -qc 'aa; af @ ADDR; pdg'`, symbol addresses from `is`).
     During this session the assistant's responses were stopped several times while reading
     those decompiled flows; work in small, documented steps.
  4. libfprint driver → fprintd → Omarchy's fingerprint setup (PAM).
* **p26 ext4 bug: mitigated 2026-10-14 with `nodelalloc`.** ext4 refuses to change delalloc on a
  remount, so the initramfs sets it at the first rw mount (`linux/initramfs/init`, `ROOT_FLAGS`,
  overridable with `SUNSTONE_ROOT_FLAGS=` on the cmdline). `linux/initramfs-25.cpio.gz`
  (`24cd5417…`, gitignored) = initramfs-24 + a second gzip'd newc cpio carrying only `/init`
  (`cpio -o -H newc -R 0:0`, `gzip -9n`; the kernel unpacks both and the later /init wins).
  Verified on v2-AN: `/` is `rw,relatime,nodelalloc` (systemd's remount keeps it), the
  reproducer (`/root/lab/holes.py DIR`) copies identically on p26. Still open: the durable fix
  (convert p26 to extents offline from the p21 rescue shell, backup first, then drop
  nodelalloc), a kernel fix + upstream report, and checking squeekboard-sunstone and the
  gst-v4l2codecs plugin built on p26 earlier.
* Carried over: microphones (parked), Bluetooth pairing, video items, accelerometer debounce.

## Guardrails (unchanged)

As in `docs/CHECKPOINT-20261012-video-day.md`. Flash recipe used tonight: hash-check the staged
image, `dd` to `/dev/mmcblk0p20` with `conv=fsync`, drop caches, sha256 of the 4239-page readback
(`iflag=direct`), then `systemctl reboot`. Never `pkill -f` with a pattern that also appears in
the SSH command line (it kills the session itself; happened twice today).
