# CHECKPOINT — 2026-09-18 — Novatek touch: the command channel found, the register framing proven, one self-inflicted pinning bug

**Resume entry point.** Supersedes `CHECKPOINT-20260917-picture-probe.md` for **touch state**; that
file remains the reference for display, backlight and GPU, and its §11 (vendor protocol extraction)
is the foundation this file builds on. Read §3 before touching the HID/touch path — there is a
footgun in it that I created and then fixed.

## 0. State in one line

Console alive on `/dev/ttyACM0`; device healthy (`/dev/input/event0..2` present, touch enumerated as
`0018:0603:6E0C.0008`). **Display works end-to-end** — currently held by a hand-started `modetest`
client showing the colour-bar test pattern (CRTC 61 → fb 63, 1200x2000, `leden out hi`, panel module
`drm=1`); the boot-durable units are **staged in the repo but not installed**, and the old
`sunstone-kiosk` unit (the one that wedged the boot) is **disabled on p26**. **Touch does not sense**:
the controller is reachable from kernel space on both channels and provably ignores everything we can
send it.

## 1. The command channel, corrected — the core result of this session

1. The vendor's two payloads (`{0x50, <mode>}` = change-mode, `{0x00, 0x69}` = reset, extracted in
   `§11` of the previous checkpoint) are **not** report IDs and **not** raw register writes.
2. **Report descriptor parsed** (fetched from the device —
   `/sys/bus/hid/devices/0018:0603:6E0C.0004/report_descriptor`): Input report IDs `0x1` (73 fields)
   and `0x4` (7 fields); **no Output reports**; **Feature report IDs only `0x02`, `0x03`, `0x0A`**.
   So `0x50` and `0x60` do not exist as report IDs at all.
3. **Register framing PROVEN** — the test was to write `{0x00,0x01}` and read:

   ```
   read after [00 01] -> 05 0d 75 08 95 01 15 00 26 ff 00 09 30 81 02 09
   ```

   That is HID **report-descriptor** content (`05 0d` Usage Page Digitizer, `75 08` Report Size 8,
   `09 30` Usage X, `81 02` Input(Data,Var)) — i.e. register `0x0001`, the HIDI2C report-descriptor
   register. **The chip's register space is addressed `{reg_hi, reg_lo}`, big-endian.**
4. Consequence — the earlier "vendor replies" were misread: `{0x60,0x00}` selects register `0x6000`,
   which does not exist, so the internal pointer stayed parked on the descriptor and every read
   returned descriptor bytes. The data was real; the interpretation was wrong.
5. **Register `0x0060`** (the register the vendor's `nvt_check_fw_reset_state()` reads 6 bytes from)
   answers with real vendor data: **`0f f0 0f f0 64 12`** — unchanged by a bus-level reset. Byte 1 is
   `0xf0`, not the `0x65` their code treats as "application firmware running"; interpretation open.
6. **Feature report `0x02`** is readable at any requested length and returns `{02, 0a}`; `0x0A` is the
   device tree's `novatek,wakeup-id`, so this looks like a static config report, not live state.
   Reports **`0x03` and `0x0A` refuse GET entirely** (`-EINVAL` at every length tried).
7. **Negative results, and they are decisive** (all with the display up and the touch enumerated):
   - mode sweep `{0x50, 0x00/0x01/0x02/0x03}` delivered **into feature report `0x02`** — the corrected
     channel — with four ~45 s tap windows: `mt-eint` **flat at 11036, 0 input events**.
   - command-register writes `{0x00 05 00 69}` and `{0x00 05 69 00}`, then `{0x00,0x05,0x50,0x01}`:
     **no IRQ reaction**.
   - an earlier hardware reset (shared CTP reset pin, via the transport reload) did move `mt-eint`
     10981 → 11035 — a one-off burst — so the controller *can* assert; it simply does not sense.

   **Conclusion: the controller is not mode-gated by anything we can send.** The remaining
   explanations are its firmware state (bootloader vs application), or vendor init we have not
   emulated (`fw-reset-state`/touch-ready handshake, `mtk_disp_notify` coupling).

## 2. Tooling — what exists, and how to drive it

`linux/sunstone-mods/sunstone_ctp_cmd/sunstone_ctp_cmd.ko` — kernel-space access to the CTP (userspace
cannot: i2c-dev returns `EBUSY` while `i2c-hid` owns address `0x01`). Params:

| param | use | example |
|---|---|---|
| `send` | raw I2C write, hex bytes | `echo "02 00 69" > .../send` |
| `read` + `rlen` | write `{reg_hi,reg_lo}`, then read `rlen` bytes | `echo 16 > .../rlen; echo "00 01" > .../read; cat .../read` |
| `feat` | HID SET_FEATURE, `RR [DD ...]` | `echo "02 50 01" > .../feat` |
| `fget` + `fget_len` | HID GET_FEATURE of a report ID | `echo 2 > .../fget_len; echo "02" > .../fget; cat .../fget` |
| `bus` / `addr` | defaults `0` / `0x01`, read-only at runtime | — |

Device-side scripts (`docs/lab/`): `sunstone_ctp_tap3.sh` (corrected-channel mode sweep with tap
windows; the current best sweep), `sunstone_ctp_order.sh`, `sunstone_ctp_sweep.sh`, plus
`sunstone_ctp_tap2.sh` (feature-channel variant).
Host tools (`docs/lab/`): `acm.py` (sole console reader), `deploy-module.sh`, `push-file.sh`,
`fetch-file.sh`.

## 3. FOOTGUN: a cached `hid_device` reference breaks recovery

**What I did wrong.** `find_ctp_hid()` uses `device_find_child()`, which returns a **reference**; I
cached the result in a module-global for the module's lifetime.

**Why it mattered.** That pin made `modprobe -r i2c_hid_of` fail, so the touch stack could not be
reloaded — the *documented recovery* for a stale HID session. Observed state: client bound, but
`/dev/input/` absent and `/sys/class/input/` empty. The module meant to help could brick the touch
path until unloaded.

**The fix.** No cached pointer: each channel resolves the device per call and `put_device()`s it
immediately. **Evidence**: with the module loaded, a full transport reload now succeeds *and* the
touch re-enumerates (3 event nodes) *and* the channel still works afterwards — which also proves the
lookup serves the new device instance rather than a stale cached one.

**Rule for anything added later:** in this module, never hold a `hid_device` (or an i2c client)
reference beyond a single operation.

## 4. Recovery procedure for the HID/touch stack (refined — client-only rebind is NOT enough)

```sh
# on the device, one command, then wait:
modprobe -r i2c_hid_of hid_multitouch i2c_hid; sleep 3
modprobe i2c-hid; sleep 1; modprobe i2c-hid-of; sleep 2; modprobe hid-multitouch; sleep 6
ls /dev/input/event*            # expect event0 event1 event2
```

Two findings that cost runs:
- **Reload the `i2c_hid` CORE too.** Unbinding/rebinding only the client (`i2c_hid_of`) left the
  session dead with no input nodes, twice.
- **Enumeration is a race** (`hid-generic` vs `hid-multitouch`), so a reload sometimes yields no input
  nodes on the first attempt. **Retry (up to ~3×) — do not conclude failure or assert on one attempt.**
- Never unbind/rebind `0-0001` as a reset mechanism; it leaves the stale-session state above.

## 5. Open questions and the next probes (in cost order)

1. **Read the neighbouring registers** with the proven framing: `0x0005` (command register), `0x0006`
   (data register), and the vendor's flash registers (`Read_Flash_MID_DID_GCM`,
   `NT36523N_flash_map` are named in the vendor module). Cheap, read-only, no reboot.
2. **Sample `0x0060` across a real chip power cycle** rather than a bus reset — a power cycle changes
   firmware state, a bus reset demonstrably does not (`0f f0 0f f0 64 12` before and after).
3. **Decide app-vs-bootloader** via the flash MID/DID/PID read. That forks the path:
   application firmware ⇒ emulate more of the vendor init (touch-ready handshake, `mtk_disp_notify`);
   bootloader ⇒ **download firmware** (blob held at `docs/lab/firmware/novatek_ts_fw_hid_inx.bin`,
   flash WRITE/ERASE command names known, protocol not yet decoded).
4. **Do NOT** keep re-running mode sweeps: `{0x50, 0x00..0x03}` through the correct report is a
   verified negative (§1.7).

## 6. Verification lessons (each of these cost real runs today)

My *checkers* failed six distinct ways while the code was right every time. Any future verification in
this project must:
1. **Derive expectations, never guess them** (guessed literals produced most false failures).
2. **Strip comments before grepping code** — but assert *documentation* claims against the raw file.
3. **Strip shell comments only at a word start** (`s/#.*//` also eats `${#VAR}`).
4. **Treat dmesg as cumulative** — assert deltas (count, act, count), not absolute totals.
5. **Never probe multi-line text with a single-line grep** (wrapped comments, split format strings).
6. **Never assert on a known-flaky race** (the enumeration above); retry and report instead.
7. **Always include a negative control** (re-inject the bug / feed bad input) so a pass means something.

Corollary: for this device, prefer asserting on **device behaviour** (dmesg deltas, register reads)
over pattern-matching my own prose.

## 7. Anti-regression rules (restated because they keep mattering)

- Never `drm=1` from a boot unit, and never `rmmod`/reload the panel module at boot — that oopsed the
  DRM stack and killed `ttyGS0` (2026-09-18). Boot keeps `drm=0`; the gate loads before the panel.
- Never `reboot` from the device shell; never `dd bs=1` a debugfs file (use `fetch-file.sh`).
- One bounded `ttyGS0` reader at a time (`acm.py`).
- Never flash `p3/p4/p5`.
- Keep the display's durable units (staged, no-`rmmod`) uninstalled until a reboot can be validated.
