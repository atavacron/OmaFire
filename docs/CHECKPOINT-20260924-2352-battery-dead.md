# Sunstone CTP — battery-dead resume checkpoint

Written 2026-09-25 03:52 UTC, parked because the live tablet battery died. This checkpoint is
successor to `docs/CHECKPOINT-20260924-2233-ctp-readiness.md`; that older file remains historical
and must not be read as a current device-health claim. No live device command was run while writing
this checkpoint.

## Where things are

| | |
| --- | --- |
| Project | `.` — the project root is not a Git worktree; do not rely on `git diff` or Git recovery here. |
| Runtime | Linux 7.2.3-dirty on the tablet; host work uses `aarch64-linux-gnu-` and the kernel build tree. Before a host build, `unset PYTHONPATH` if the Hermes TUI has set it. |
| Live path | The tablet was the p20 Arch/Omarchy shell, serial `/dev/ttyACM0`, USB `0525:a4a7`; QinHeng owns `ttyACM0`. This path is carried forward and must be rechecked when the tablet is charged. |
| Services | No service was intentionally changed for this park. The last live closeout had no `labwc`, `foot`, or `seatd` running; that device state is carried forward from the prior live check, not re-read now. |
| Credentials | None needed for this checkpoint. |
| Ports | No project listener was intentionally left running. |
| Parked because | The battery is dead, so further live CTP work is not justified until charging and a new bounded-budget decision. |

## Resume in N commands

Run these only after the tablet is charged and the user has authorized a live step. The first two
commands are host-only; the third is the minimum live readiness check.

```sh
cd .
# Host readiness: expect the two source/artifact hashes printed and the stale in-tree .ko present.
sha256sum linux/sunstone-mods/sunstone_ctp_cmd/sunstone_ctp_cmd.c \
  linux/sunstone-mods/sunstone_ctp_cmd/sunstone_ctp_cmd.ko
# Corrected source should print 10a142a096ff668dd642d78cdc11989ac6f1d19ed6fe745476b9944ec209d9d2.
# The in-tree .ko should still print 26e1e8b91d6f4299f2b9455f81e720d7c5a760654c0871ced0fb083cd13b0ace and is stale.

# Live readiness only after charge/authorization: expect the shell marker and the tablet identity.
# Do not run this merely to test the checkpoint.
unset PYTHONPATH
ACM_DEV=/dev/ttyACM0 ./docs/lab/wait-shell.sh 2
```

Do not start a new live sequence from this checkpoint by reflex. If a later `continue` names the
next step, it authorizes that named step only.

## Verified state at checkpoint

All values below are either measured on the host at park time or explicitly marked as carried
forward from the last live closeout.

```text
host date:                         2026-09-25 03:52 UTC
source SHA-256:                    10a142a096ff668dd642d78cdc11989ac6f1d19ed6fe745476b9944ec209d9d2
in-tree stale .ko SHA-256:         26e1e8b91d6f4299f2b9455f81e720d7c5a760654c0871ced0fb083cd13b0ace
corrected isolated artifact SHA:  eaa8388ed357e86b8f005c7a47f2d136c17961de2984710745e98420e6845e33
corrected source/checkpoint gate: PASS 27/27 (ad-hoc, host-only; final tree before this new checkpoint)
live battery:                      DEAD / tablet off or charging; user-reported
corrected live replay:             NOT RUN
```

The old live response remains only this exploratory transport observation:

```text
SET:  0b 0b 00 f8 f4 03 64 f0 03 00 08 00
data: 0b 3e 0c 00 00 01
```

It used context base `0x0003f004`, producing `64 f0 03`. The reset-state producer loads
`NT36523N_memory_map + 4` (`0x0002fd00`) and ORs `0x60`, so the corrected context bytes are
`60 2f 00`. The old response is **not** a predicate negative and does not establish whether the
controller is application-ready.

The corrected offline reset frame is:

```text
SET_FEATURE 0x0b: 0b 0b 00 f8 f4 03 60 2f 00 00 08 00
Linux GET count: 6
```

## Why it was parked

1. **Battery constraint is decisive.** The tablet battery is dead. A live command would spend the
   next charge cycle without producing a trustworthy result; no live I/O is allowed from this park.
2. **The previous live result was misclassified and then corrected offline.** The `0x3e` response
   used the wrong context and the wrong Linux count, so it cannot close the touch investigation.
3. **The host-side helper is corrected and bounded.** The source now uses Linux HID count `n`, the
   SET length field `n+2`, and caller-supplied `vctx | payload[0]`. The host frame/source gate passed
   27/27 and an isolated ARM64 build succeeded; the built artifact was not deployed and was removed
   after verification.

## Open question (this is what is tabled)

When the tablet is charged, should the next authorized live slice perform the corrected read-only
reset-state operation, or continue the vendor initialization-chain analysis without a device probe?

- If the next user authorizes the corrected live replay: rebuild the helper in an isolated host
  directory, record that exact artifact hash, transfer it without loading, then perform only the
  corrected `0x60` read-only operation with operator coordination. Interpret only the response as a
  vendor observation after checking all frame/context dimensions; do not call the result a
  predicate negative merely because the returned state differs.
- If no live replay is authorized: continue offline by comparing the vendor initialization chain
  with mainline `i2c-hid`, panel power/reset coordination, and the Novatek driver. Do not spend
  battery on repeated context guesses.

Narrower options that survive regardless:

1. **Offline vendor-chain comparison** — no device side effect; currently the leading hypothesis is
   that mainline HID startup omits vendor reset/trim/display-coupling initialization, but this is not
   proven.
2. **Fresh isolated helper build** — deterministic and host-only; do not deploy the stale in-tree
   `.ko` under the same filename.

## Deliberately NOT done

- No corrected live replay, controller reset, mode sweep, firmware read/write, flash, reboot,
  poweroff, partition change, or recovery operation.
- No speculative `0x9f`, reset, or mode write based on the old `0x3e` response.
- No claim that the tablet is safe to probe merely because the old module was unloaded and its
  temporary file removed; the battery is now the hard blocker.
- No use of the device clock for chronology: the last live device clock was wrong (`2026-08-05 UTC`).
- No persistent service/config changes made by this park.

## Closed — do not re-open

- The old `0x3e` result is **not** a valid reset-state predicate verdict; its context was wrong.
- The old Linux `n+2` GET count is superseded by Linux HID count `n`; `i2c-hid` supplies the
  two-byte response envelope.
- The corrected frame is context `60 2f 00`, fixed 12-byte SET, encoded length `n+2` (`8` for
  `n=6`), and Linux count `6`.
- The in-tree `.ko` is stale and must not be deployed. The verified isolated artifact hash is
  `eaa8388ed357e86b8f005c7a47f2d136c17961de2984710745e98420e6845e33`, but the artifact was removed;
  rebuild before any future deployment.
- No touch fix has been demonstrated. The controlled tap/drag capture still reported `events=0` and a
  flat CTP IRQ count at `1`.

## Files

| file | role |
| --- | --- |
| `docs/CHECKPOINT.md` | canonical index; the single `NEWEST / RESUME HERE` pointer must be updated to this file. |
| `docs/CHECKPOINT-20260924-2352-battery-dead.md` | this resume checkpoint. |
| `docs/CHECKPOINT-20260924-2233-ctp-readiness.md` | prior detailed protocol/context evidence; historical, not current device health. |
| `linux/sunstone-mods/sunstone_ctp_cmd/sunstone_ctp_cmd.c` | corrected host helper source; Linux HID count is `n`. |
| `linux/sunstone-mods/sunstone_ctp_cmd/sunstone_ctp_cmd.ko` | stale historical in-tree binary; do not deploy. |
| `docs/lab/acm.py` | serial transport helper; recheck ownership/readiness after charging. |
| `docs/lab/deploy-module.sh` | deployment helper; use only with a fresh hash and explicit authorization. |
| `docs/lab/ctp_tapcheck.py` | historical input-capture helper; tablet copy was removed. |
| `docs/lab/sunstone-extract/modules-lcm/i2c-hid-nt36523n.ko` | extracted vendor module oracle; SHA-256 `60fa63cb7f509a62696f8a574432fcc08a17a276d3f5679e88dd4580e51e71df`. |

## Park closeout

This park changed only project documentation and the canonical index; it did not touch the tablet,
load a module, run a device command, or change a service. The host source and stale artifact hashes
were re-read at park time. A future session must re-run the host verification if it edits any cited
source/checkpoint, and must re-measure live state only after charging and explicit authorization.
