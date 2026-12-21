# Fingerprint sensor (power key)

**State as of 2026-12-20: the reader works. A finger is enrolled through the Goodix TA and the
TA matches it, as the unprivileged user, on the mainline kernel.** What is left is the Linux
side: a libfprint driver, fprintd, and Omarchy's lock screen. Read "2026-12-20" first; the
2026-10-13 text below is the earlier plumbing record.

## 2026-12-20: what the HAL really does, and the way past the token

The work of 2026-10-14 stopped at "ENROLL does not arm the sensor without a gatekeeper token".
Three things undo that, all from reading Fire OS's own client (`work-super/fp/lib64/libgf_hal.so`,
full symbol table in `.gnu_debugdata`, decompiled with Ghidra through REA) and one public
port of the same sensor elsewhere:

* **The IRQ loop was wrong, not the sensor.** `hal_milan_irq()` keeps *one* 0x4ffa8 buffer for a
  whole interrupt and never clears it between the calls of one drain; the control block near the
  end is armed once (`+0x4fd65` = 0x02000000, `+0x4fd94` = 0x200, `+0x4ff9c` = 1) and the TA's
  answer in `+0x4ff9c` (2, 4, 5 = "call again") is then left alone. `gf-enroll` zeroed the buffer
  and forced 1 every call, so every touch ended after the first reply. Reply: `+0x60` irq_type
  (0x2 FINGER_DOWN, 0x4 FINGER_UP, 0x80 IMAGE, 0x400 ONE_FRAME_DONE, 0x4000 FDT), `+0x64` op
  (0 enroll, 1/2 authenticate), `+0x4fcc0` group, `+0x4fcc4` finger, `+0x4fcc8` (u16) samples
  remaining. The return status of the call that carries a frame is the sample verdict (1064
  `MATCH_FAIL_AND_RETRY`, 0 = accepted / matched).
* **The enroll gate is the challenge, not the signature.** [wrobelda/goodix-fp-spi-linux](https://github.com/wrobelda/goodix-fp-spi-linux)
  runs the same GF3626ZS1 (Xiaomi Pad 5 Pro, QSEE) on Linux with fprintd: `PRE_ENROLL` returns a
  nonce; an `ENROLL` token carrying that nonce and nothing else is accepted. The buffers are
  identical to ours minus 4 bytes of header (their command bodies start at +100, ours at +0x60).
  Templates are then written by the TA into its own secure storage, `SAVE` (1012) with the group
  and finger the enrolment reported; `AUTHENTICATE_FINISH` (1086, 0x78) closes a match.
* **The TA has four command classes** (the first `TEEC_InvokeCommand` function id): 1 normal, 2
  client, 3 factory test, 4 dump. Command ids are the HAL's `cmd_id_table` values minus one.
  Probed live on this TA: class 3 knows `TEST_UNTRUSTED_ENROLL` (1060), `TEST_UNTRUSTED_AUTHENTICATE`
  (1061), `TEST_DELETE_UNTRUSTED_ENROLLED_FINGER` (1062), `TEST_POLLING_IMAGE` (1098),
  `TEST_GET_VERSION` (1037), `TEST_CANCEL` (1066), `TEST_RESET_CLEAR` (1100) and more; it does
  **not** know `TEST_DATA_NOISE_BASE` (1097), so the public project's "no finger, no enrolment"
  raw-frame capture does not transfer as it stands. Class 1: `LOCKOUT` 1090, `PAUSE_ENROLL` 1091,
  `UPDATE_CONFIG` 1109, `SCREEN_ON/OFF` 1017/1018 exist; `UNTRUSTED_PAUSE_ENROLL` 1092,
  `ESD_CHECK` 1019 do not. Unknown ids answer 1070, wrong buffer lengths TEEC BAD_PARAMETERS.

Live state on the tablet (2026-12-20 22:13): the nine Fire OS TAs are installed again as the
`fireos-optee-tas` package (the December reflash had dropped the hand-copied files),
`/dev/goodix_fp` is group `teeclnt` (`etc/udev/rules.d/71-sunstone-goodix-fp.rules` in the
overlay) and `alarm` is in that group, so the research runs unprivileged over SSH.
`tools/gf-probe.c` (build on the tablet: `gcc -O2 -Wall -o gf-probe gf-probe.c -lteec`, copy in
`~/lab/fp/`) replaces `gf-enroll`: `info`, `raw`, `scan` (finds accepted buffer lengths),
`poll`, `enroll [secs] [--bad-challenge]`, `auth [secs]`, `save`, `remove`, `cancel`, with
`-S DIR` keeping every IRQ payload.

### Enrolment and unlock, proven 2026-12-20 22:20-22:27

With the owner swiping the key, `gf-probe -S out enroll 150`:

* `ENROLL` with the challenge arms the sensor (op 0 in every reply). Each swipe: FINGER_DOWN
  (`irq_type` 0x2, cont 2), then the continuation call returns IMAGE (0x80) whose status is the
  sample verdict: 0 accepted, 1045 `DUPLICATE_AREA` (same spot of the finger), 1012
  `ACQUIRED_IMAGER_DIRTY`, 1011 `ACQUIRED_PARTIAL`. An accepted frame carries the assigned finger
  id at `+0x4fcc4` and `samples remaining` at `+0x4fcc8`: 15 samples, counting down. Run 1 took
  20 swipes for 11 samples and the window ended at 4 left; run 2 finished with 14 of ~18 accepted.
  The in-progress enrolment lives in the TA session: it must finish in one run.
* `remaining == 0` with the finger id set: `SAVE` (1012, group 0 and the id at +0x60/+0x64)
  returned 0, `ENUMERATE` listed `group 0 finger 0x898c777a`, and a fresh session listed it
  again. So the TA's secure storage works here (REE FS plus RPMB through the stock
  tee-supplicant; nothing had to be set up for it).
* `gf-probe -S out auth 120`: `AUTHENTICATE` (op 1), each swipe with the enrolled finger: IMAGE
  status 0 with the finger id; `AUTHENTICATE_FINISH` (1086, body +4 byte-swapped irq_type, +8
  byte-swapped op, +12 group and finger) returned 0 on 14 of 14 swipes; another finger: 1064
  `MATCH_FAIL_AND_RETRY`. `AUTHENTICATE` is one-shot: re-arm after every verdict.
* No image data reaches the normal world in either mode (only per-frame metrics at
  `+0x4fcc4..+0x4fd01`), so matching on host is not an option with this TA build; the driver is
  match-on-device.

Each swipe raises 3-4 sensor interrupts: finger down, then idle `irq_type` 0 replies, finger up
(0x4); FDT (0x4000) appears between swipes. Polling `GF_CMD_IRQ` without an interrupt reports
nothing; a fresh interrupt always starts a new drain with the control block re-armed.

### The Linux stack, in progress (2026-12-20 22:50): driver written, package not yet built

**libfprint driver `goodix-tee`**: written, compiles only on paper so far (the build on the
tablet has not got past `makepkg`'s own checks yet). It lives in the patch
`packaging/libfprint-sunstone/0001-goodix-tee-driver.patch`, applied to the upstream 1.94.100
tarball, and adds:

* `libfprint/drivers/goodixtee/goodixtee.c`: a match-on-device driver in the shape of
  `goodixmoc`. Every action runs in a worker thread (the TEE calls block, the sensor is
  interrupt driven); progress and results go back to the main loop with
  `g_main_context_invoke`; `cancel()` sets a flag the worker sees at its next 100 ms poll of
  the interrupt line and then sends `GF_CMD_CANCEL` and completes with `CANCELLED`.
  open: `/dev/goodix_fp` power, reset, IRQ, then the TEE session and DETECT/INIT/INIT_FINISHED;
  close and suspend power the sensor off. enroll: `PRE_ENROLL`, `ENROLL` with the challenge,
  the IRQ drain per interrupt, `fpi_device_enroll_progress` (15 stages; a rejected swipe is a
  retry error: duplicate area -> REMOVE_FINGER, dirty -> GENERAL, partial -> CENTER_FINGER),
  `SAVE`, and the print gets `description` "goodix-tee/<group>/<id>". verify and identify:
  `AUTHENTICATE` against the group, one swipe's verdict, `AUTHENTICATE_FINISH`; identify finds
  the gallery print whose description carries the TA's matched id. list: `ENUMERATE`. delete:
  `REMOVE`. The driver logs `goodix-tee: sample accepted remaining=N`, `... rejected:
  duplicate-area|dirty|partial|other`, `... match finger=...` and `... no match` at info level,
  for the onboarding panel to read from the journal.
* a small core change: udev devices can be matched by a misc character device's kernel name
  (`FPI_DEVICE_UDEV_SUBTYPE_MISC`, `FpIdEntry.misc_name`, `fpi_device_get_udev_data`),
  because libfprint only knew spidev and hidraw before; the driver's table names `goodix_fp`.
* meson: a `teec` helper (`libteec`, with `tee_client_api.h`) and the driver in the list.

**`packaging/libfprint-sunstone/`**: PKGBUILD (`arch=(aarch64)`, `provides=(libfprint=1.94.100
libfprint-2.so)`, `conflicts=(libfprint)`, depends on `optee-client`), the patch and a README.
It also installs `/usr/share/libfprint/goodix-tee.ready` (what Omarchy's
`omarchy-hw-fingerprint` waits for) and a `fprintd.service` drop-in setting
`G_MESSAGES_DEBUG=libfprint-goodix-tee`, without which fprintd drops the driver's info lines.

State of the build (staged on the tablet in `~/lab/fp/pkg/libfprint-sunstone/`, tarball,
patch and PKGBUILD in place, checksums right): three `makepkg` runs failed on option names
(`introspection` and `doc` are booleans: now `false`), one on the missing `teec` helper entry
(fixed); the last one only on the patch's checksum after that fix (fixed). **The next step is
one clean run**:

    rm -rf /tmp/mkpkg/libfprint-sunstone
    cd ~/lab/fp/pkg/libfprint-sunstone && BUILDDIR=/tmp/mkpkg makepkg -f

Expect compile errors in the driver on the first real build (it has not been through a
compiler). Then, as root: `pacman -U --ask 4 libfprint-sunstone-*.pkg.tar.zst` and
`pacman -S fprintd` (ALARM has 1.94.5; its `libfprint-2.so=2-64` is satisfied by ours). Check:
`fprintd-list alarm` lists the reader, `journalctl -u fprintd` shows the device.

**Onboarding panel (not started)**: the plan is a first-party Quickshell plugin
`omarchy.fingerprint` under `tools/omarchy-arm/shell/plugins/fingerprint/` (manifest, a
`Backend.qml` wrapping `Quickshell.Io` processes for `fprintd-list/-enroll/-delete/-verify` plus
a `journalctl -u fprintd -f -o cat` tail for the coaching lines, a hand picker, an enrol view
with a 15-segment ring, a list with delete and test, and "Use fingerprint to unlock", which runs
`omarchy-apply-lock`). Summoned with `omarchy-shell shell summon omarchy.fingerprint`. The
subagent given this brief was cut off by a usage limit before writing anything. Two fork
scripts need a change for the tablet: `omarchy-setup-security-fingerprint` installs
`libfprint-git` from omarchy-pkgs (no such repo on the tablet; skip when our package provides
libfprint, and add `--skip-enroll` so the panel can call it for the sudo/polkit PAM lines).

After that: reboot (owner) and suspend/resume checks (template still listed, sensor back).

The raw-frame routes (class 3 `TEST_UNTRUSTED_ENROLL`, whose buffer length is still unknown, and
`TEST_POLLING_IMAGE`) are no longer needed for unlock and stay unexplored.

## 2026-10-13 record

The sensor is a Goodix GF3626ZS1 (Milan family) whose SPI bus belongs to the secure world: the Goodix trusted application in OP-TEE 3.14 (`<uuid>`, from Fire OS) drives the sensor, and Linux only switches power, reset and its interrupt.

## Working

- **OP-TEE**: `/dev/tee0` through the lab module `sunstone_optee_live` (adds `/firmware/optee` at runtime); `optee-client` 3.14.0 installed (`packaging/optee-client`), the nine Fire OS TAs in `/usr/lib/optee_armtz`. `tools/optee-ta-open.c` opens a session to the Goodix TA (and six others).
- **Kernel side of `/dev/goodix_fp`**: `linux/sunstone-mods/goodix_fp_tee` (driver, DT `goodix,fp-tee`: power `pio 113`, reset `pio 117` active low, IRQ `pio 9` rising, wakeup-source) and `sunstone_fp_live` (lab DT node). A reset gives 4 IRQs; an un-initialized, powered sensor pulses ~50 IRQ/s, so it starts powered off.
- **Sensor detection**: `GF_CMD_DETECT_SENSOR` succeeds once the secure world's clock request is answered (below); the TA returns the sensor configuration (chip type 0x2b = GF_CHIP_3626ZS1, series 1 = Milan).

## Key finding: MediaTek REE clock control (OP-TEE RPC 0x10)

Before it uses the fingerprint SPI controller, the secure world sends OP-TEE RPC `0x10` asking the normal world to enable a named clock group. Fire OS's kernel (`CONFIG_OPTEE_REE_CLK_CTRL`, vendor `optee.ko`: `optee_clkctrl_init`, `handle_rpc_func_kree_clock_control`; RPC 14 is a console flush) answers it; mainline OP-TEE forwards it to `tee-supplicant`, which rejects it ("Cmd [0x10] not supported"), and the TA then reports `GF_ERROR_SENSOR_NOT_AVAILABLE` (1062).

- Message: one `VALUE_INPUT` parameter; `a`+`b` = clock-group name (up to 16 chars), `c` = 1 enable / 0 disable; result 0, or `0xffff000a` when the group is unknown or the clock fails.
- Groups are the child nodes of the vendor DT's OP-TEE node: `gcpu`, `ecc`, `spi_fpr { clocks = <&infracfg_ao CLK_INFRA_AO_SPI4>; }` (`spi@11018000`).
- Lab proof: `sunstone_spiclk_live` (holds the SPI clocks on) plus a `tee-supplicant` patched to answer `0x10` with success → DETECT status 0.
- Durable fix, done: kernel #27 (`linux/kernel-27`, patch 0003) answers RPC `0x10` with clock groups from the OP-TEE DT node; v2-AM adds the OP-TEE (`spi_fpr`) and fingerprint nodes. Flashed 2026-10-13: DETECT works with the stock tee-supplicant and no lab modules. Still to describe: the `gcpu` and `ecc` groups (the secure world asks for `gcpu`; mapping in `linux/kernel-27/README.md`).

## Initialization works (2026-10-14, v2-AN)

`gf-cmd --power 1000:544:0x218=04 1001:0x158 1005:100` (one TA session) → all three return 0:

- `GF_CMD_DETECT_SENSOR` (1000): config block at 0x60 (chip type 0x2b GF3626ZS1, series 1 Milan, …).
- `GF_CMD_INIT` (1001, 0x158 B, sent zeroed = first run without cached OTP): sensor parameters
  from 0x60 (0xa0, 0x24, 0x2c, 0xa0, 0xa0, 0x0a, …) and the sensor's OTP blob at 0x8c, length
  at 0x14c (0x40 = 64 bytes, starting with the ID string `S3R531.`). Fire OS caches the blob in
  its data directory and passes it back in later INITs (the TA then skips re-reading it).
- `GF_CMD_INIT_FINISHED` (1005, 100 B): returns 0x010e at 0x60.
- The secure world requests the `gcpu` clock group during these commands (still undescribed).

## Enroll mode (2026-10-14, v2-AP)

After DETECT, INIT and INIT_FINISHED in one session, `GF_CMD_ENROLL` (1007, 0xb0 bytes: group
id at 0x60, a 69-byte hw_auth_token at 0x6a, sent zeroed) returns 0. The sensor then interrupts
and `GF_CMD_IRQ` (1016, 0x4ffa8-byte buffer) returns 0. `gf-cmd` has a `wait[:SECONDS]` step for
the interrupt. Touches on the power key raise sensor interrupts (counted in sysfs), but with
this sequence the IRQ replies carry only the zero header. Adding the Android order before ENROLL
works command by command: `GF_CMD_SET_ACTIVE_GROUP` (1014, 100 B, group id at 0x60) returns 0,
`GF_CMD_PRE_ENROLL` (1006, 0x68 B) returns 0 with an 8-byte challenge at 0x60. Decoding the
enroll flow further is still open.

## Enroll vs authenticate (2026-10-14, v2-AQ)

The capture path is being reverse-engineered with `tools/gf-enroll.c` (full session: DETECT, INIT,
INIT_FINISHED, SET_ACTIVE_GROUP(0), then enroll or authenticate, then GF_CMD_IRQ on each touch).

- **ENROLL (1007)** returns status 0 but does **not** arm the sensor: a finger on the glass
  raises no finger-detect interrupt, and the IRQ reply's event mask (reply+0x60) stays 0. ENROLL
  carries a 69-byte `hw_auth_token` at 0x6a that we send zeroed; Android fills it from gatekeeper
  after the user authenticates with the PIN/password (PRE_ENROLL (1006) returns the 8-byte
  challenge the HAT must echo). Without a valid HAT the TA accepts the command but never starts
  enroll. This is the enroll blocker.
- **AUTHENTICATE (1010, 0x78 B, operation id at 0x60, no HAT)** returns 0 and **does arm the
  sensor**: a real touch produced IRQ reply event mask **0x00000002 with cont (reply+0x4ff9c) = 2**
  (cont==2 means the HAL re-sends IRQ for the next step of the same touch, without waiting for a
  new hardware interrupt). The IRQ command's input buffer is set before the call: reply+0x4fd65 =
  0x2000000, reply+0x4fd94 = 0x200, reply+0x4ff9c = 1.

So authenticate is the way in without Android's gatekeeper. Open: decode the per-touch event
sequence (the cont==2 continuation: finger-down, image, match/no-match, matched finger id) and the
match result fields; then an enroll path that works without a HAT (candidate:
GF_CMD_TEST_UNTRUSTED_ENROLL / OPERATION_TEST_UNTRUSTED_ENROLL, the factory enroll that skips the
HAT). Note: polling GF_CMD_IRQ without a real hardware interrupt reports nothing, so capture must
be driven from the sensor's finger-detect interrupt.

## TA calling convention (Fire OS libgf_ca / libgf_hal)

`TEEC_InvokeCommand(session, 1, p0 = MEMREF_TEMP_INOUT {struct buffer}, p1 = VALUE_INOUT {a = GF_CMD id, b = HAL status on return})`. Ids and status codes come from the HAL's own tables (`cmd_id_table`, `err_table`): e.g. 1000 DETECT_SENSOR (544-byte buffer), 1001 INIT (0x158), 1005 INIT_FINISHED (100), 1007 ENROLL, 1010 AUTHENTICATE, 1013 REMOVE, 1015 ENUMERATE, 1016 IRQ. `tools/gf-cmd.c` sends one command and dumps the reply.

## Next

1. `gcpu` / `ecc` clock groups: in the board DT (vendor indices: `gcpu` = `CLK_INFRA_AO_GCPU`,
   `_66M_BCLK`, `_133M_BCLK`; `ecc` = `CLK_TOP_ECC` + `CLK_INFRA_AO_ECC_66M_HCLK`), boot image
   v2-AQ (kernel #29) **flashed 2026-10-14**: "3 REE clock group(s)", init without any "unknown group",
   enable counts balanced afterwards.
   Plumbing done 2026-10-14: the Fire OS TAs are a package (`packaging/fireos-optee-tas`,
   proprietary, built from the local extraction); Omarchy's `omarchy-hw-fingerprint` reports the
   TEE reader once a libfprint driver installs `/usr/share/libfprint/goodix-tee.ready`
   (tools/omarchy-arm 202389d4).
2. ~~Init sequence~~ (works, above); next the enroll / verify flow: ENROLL (1007) puts the TA in enroll mode, each sensor IRQ is answered with GF_CMD_IRQ (1016), which reports finger down / image / progress.
3. A libfprint driver → fprintd → Omarchy's fingerprint setup (PAM).

Lab tools: `linux/sunstone-mods/sunstone_spiclk_live` (SPI clocks on, `mask=`), `sunstone_reg_on` (hold named regulators on; the MT6359 LDOs refuse without DT constraints).
