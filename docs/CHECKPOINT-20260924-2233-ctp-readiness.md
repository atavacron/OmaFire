# CHECKPOINT — 2026-09-24 — exploratory CTP probe; later context audit invalidated the verdict

## Scope and safety

Project-only continuation in `.`. The live tablet was the p20
Arch/Omarchy shell. No partition write, filesystem repair, recovery flash, firmware write, bootloader
change, or persistent service/config change was made. The temporary kernel command module and its
`/tmp` file were removed after the exact read-only probe.

## Resume point reviewed

The canonical pointer in `docs/CHECKPOINT.md` was updated after the helper correction. The preceding
checkpoint's authorized next step was one exact, battery-bounded, read-only `0x60` replay. That step
was completed without a reset, mode change, firmware operation, or tap sweep.

## What was actually tested

A 90-second raw `/dev/input` capture was run with operator confirmation that a tap and drag were
physically performed. The result was:

- `events=0`.
- The CTP `mt-eint` interrupt count remained flat at `1` during the final controlled pass.
- The temporary module was present only after the capture and was not part of the capture's event
  source.
- Labwc/foot/seatd were not running during the final read-only pass, so the final result isolates the
  controller/transport path from compositor state.

The earlier two captures in the pause checkpoint also reported `events=0` with a flat IRQ count. The
new controlled pass removes the prior timing-coordination uncertainty; it does **not** prove that
every prior finger movement was inside a capture window.

## Correction: the live probe was not a valid vendor replay

The original live result is retained as historical evidence only:

```text
SET:  0b 0b 00 f8 f4 03 64 f0 03 00 08 00
returned data: 0b 3e 0c 00 00 01
```

That frame used context base `0x0003f004`, producing `64 f0 03`. The later independent audit
of `nvt_check_fw_reset_state` at `0x4480` showed that this call site loads
`NT36523N_memory_map + 4`, whose stored word is `0x0002fd00`, then ORs `0x60`. Its correct context
is therefore:

```text
0x0002fd00 | 0x60 = 0x0002fd60
context bytes: 60 2f 00
```

The historical `0x3e` response is an **exploratory HID transport observation**, not a valid
reset-state predicate verdict. The SET's fixed 12-byte shape and the returned six data bytes do
not repair the context mismatch. Do not cite the old `0x3e` result as evidence that the controller
is or is not application-ready.

The corrected offline frame is:

```text
0b 0b 00 f8 f4 03 60 2f 00 00 08 00
```

No corrected live replay has been run. The tablet remains untouched by this correction.

The vendor module used for the correction is `docs/lab/sunstone-extract/modules-lcm/i2c-hid-nt36523n.ko`
(SHA-256 `60fa63cb7f509a62696f8a574432fcc08a17a276d3f5679e88dd4580e51e71df`). The key call-site
instructions are `nvt_check_fw_reset_state` `0x4480` (`map + 4`, OR `0x60`, compare returned data
offset 1), `nvt_get_fw_pipe` `0x596c` (`map + 4`, OR `0x51`), and `CTP_I2C_READ` `0x394c` (fixed
12-byte SET, encoded `n+2`, then a low-level GET whose Linux equivalent is data count `n`).

The corrected call-site table is:

```text
operation     map index   stored word   command    context word   context bytes
reset state   +4          0x0002fd00   0x60       0x0002fd60     60 2f 00
firmware pipe +4          0x0002fd00   0x51       0x0002fd51     51 2f 00
```

`nvt_check_fw_reset_state` and `nvt_get_fw_pipe` both load map entry `+4`. The old `0x3f004` value
is a valid map entry (`+0`) but belongs to a different runtime context, so the prior probe was
misclassified. The helper now documents the corrected `vctx=0x2fd00` reset-state example.

## Corrected helper semantics

The Linux `hid_hw_raw_request()` GET count is the vendor data length `n`, not `n+2`: the mainline
I2C-HID transport supplies the two-byte response-length envelope itself. The vendor's encoded SET
field remains `n+2`. For reset state (`n=6`):

```text
SET_FEATURE 0x0b: 0b 0b 00 f8 f4 03 60 2f 00 00 08 00
Linux GET count: 6
```

For firmware pipe (`n=2`):

```text
SET_FEATURE 0x0b: 0b 0b 00 f8 f4 03 51 2f 00 00 04 00
Linux GET count: 2
```

The old, exploratory live call is retained for comparison only:

```text
old reset:     SET 0b 0b 00 f8 f4 03 64 f0 03 00 08 00; Linux GET count 8; returned 6 bytes
old firmware:  SET 0b 0b 00 f8 f4 03 55 f0 03 00 04 00; Linux GET count 4; returned 4 bytes
```

The returned `0b 3e 0c 00 00 01` remains transport evidence, but neither old call is an exact
vendor predicate observation because the reset context was wrong and the helper was passing the
wire length to Linux. The corrected frames above have not been sent to the tablet.

## Offline vendor chain

The corrected initialization path reconstructed so far is:

```text
nvt_i2c_hid_probe
  -> panel/LCM reset coordination
  -> nvt_ts_check_chip_ver_trim_and_idle (0x5654)
       -> nvt_init_cmd_reg (0x54c4)
       -> nvt_bootloader_reset (0x3fb0)
       -> nvt_init_cmd_reg
       -> nvt_sw_reset_and_idle (0x5268)
       -> nvt_stop_crc_reboot (0x4e40)
       -> NVT ID read
  -> nvt_get_flash_info
  -> nvt_bootloader_reset + 1000 ms wait
  -> nvt_get_fw_cus_settings / nvt_get_fw_info
  -> mtk_disp_notifier_register
  -> nvt_fwupg_init
  -> nvt_esd_protect_init
```

The vendor `nvt_check_fw_reset_state` predicate compares returned data offset 1 against
`[expected, 0xaf]`, where the expected state varies by caller (`0xa0`, `0xa1`, or `0xa3`). This is a
branch predicate, not a complete application/bootloader diagnosis.

Mainline `i2c-hid` parses the descriptor, allocates HID buffers, and requests the IRQ, but it does
not execute this vendor initialization/display-coupling chain. That remains the leading offline
hypothesis; it is not yet a proven cause.

## Evidence boundary

- Historical live response: exploratory only; wrong reset context and incorrect Linux GET count.
- Corrected helper frame/source checks: **PASS 27/27** (ad-hoc, host-only; includes wrong-context,
  wrong-length, and wrong-size negative controls, plus the isolated compile checks).
- Corrected module isolated build: **PASS**. Source SHA-256
  `10a142a096ff668dd642d78cdc11989ac6f1d19ed6fe745476b9944ec209d9d2`; isolated artifact SHA-256
  `eaa8388ed357e86b8f005c7a47f2d136c17961de2984710745e98420e6845e33`; `vermagic
  7.2.3-dirty SMP preempt mod_unload aarch64`. The isolated build artifact was not deployed and
  was removed after verification; the in-tree `.ko` is the older historical artifact
  (`26e1e8b91d6f4299f2b9455f81e720d7c5a760654c0871ced0fb083cd13b0ace`) and is **stale**.
- Corrected live replay: not run; no further battery use justified yet.
- Touch fix: **not achieved**. No reset, mode sweep, firmware write, flash, reboot, poweroff, or
  partition change is implied by this correction.

## Live closeout

Final read-only checks returned:

- `Linux 7.2.3-dirty`; PID 1 `systemd`.
- Root mounted `ext4 rw,relatime`.
- CTP IRQ line remained at count `1`; the panel IRQ was distinct at `238`.
- `i2c_hid`, `i2c_hid_of`, `hid_multitouch`, and the panel helper remained loaded.
- No `labwc`, `foot`, or `seatd` process was running.
- `sunstone_ctp_cmd` was unloaded successfully (`rmmod` return 0).
- `/tmp/ctp_tapcheck.py` and `/tmp/sunstone_ctp_cmd.ko` were removed and verified absent.

The device's serial `date` was wrong (`2026-08-05 UTC`), so its timestamp is not evidence of the
host date. The host clock and ACM channel were independently available. Do not use the device clock
for chronological claims.

## Recovery boundary

No reboot, poweroff, flash, or partition operation was performed. Fire OS recovery material was not
touched. The p20/p21 block-device symlinks were absent in this root environment, so this pass did
not independently inspect their names; the absence of writes is the verified boundary, not a new
partition audit.

## Next decision

Do not deploy the stale in-tree `.ko` and do not spend another live battery cycle yet. The corrected
helper has passed the host frame/source verifier and an isolated build, but its final artifact was
removed rather than retained as a second stale copy. If a later live replay is justified, rebuild
in isolation again, record that exact artifact's hash, perform one bounded read-only `0x60` operation
with operator coordination, and clean up immediately. The fallback is to leave the controller
untouched and continue the vendor-chain analysis rather than guess another context.
