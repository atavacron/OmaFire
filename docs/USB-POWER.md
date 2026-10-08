# USB power on the Fire Max 11 (sunstone) — the 15 W fix

**Status: working, measured, and survives reboots.** As of 2026-09-26 the tablet takes up
to 3.0 A (15 W) from this PC's USB-C port instead of 500 mA, and it now charges its
battery while the desktop runs instead of slowly draining it.

Forensic detail, register decodes and the full measurement log:
`docs/CHECKPOINT-20260926-usb-power-15w.md`. This file is the short version.

---

## The trap: `bMaxPower 0mA` looks like the problem, but it isn't

The gadget advertises `MaxPower 0mA` / `Self Powered`, which looks like "the tablet isn't
asking for power". It is a red herring, and it **cannot** be fixed there:

- `drivers/usb/gadget/legacy/serial.c:137` hardcodes `.bmAttributes = USB_CONFIG_ATT_SELFPOWER`.
  Legacy gadgets never set `MaxPower`, so `encode_bMaxPower()` (`composite.c:529`) sees the
  self-powered bit, takes `c->MaxPower` = 0, and returns 0.
- That function **hard-clamps**: `min(val, 500U) / 2` below SuperSpeed, `min(val, 900U) / 8`
  for SS. This port is 480M-only, so 500 mA is the most the descriptor can ever express.
  15 W is not encodable, by design.
- Linux hosts don't enforce it regardless — `usbcore` uses `usb_get_max_power()` only for
  autosuspend budgeting (`core/sysfs.c:65`, `hub.c:5300`).

We deliberately left the descriptor alone. Filling it in has a downside here: the gadget's
`power/control` is `on` today, and giving `usbcore` a real budget could let it autosuspend
the tablet, which would cost us the ACM console. (If the console ever moves to a configfs
gadget, `configs/*/MaxPower` is writable — `configfs.c:532` — so it can be set honestly
with no kernel change.)

## What the port and the tablet actually are

- **This PC's port** carries the tablet on bus 3 port 1 at 480M (chipset xHCI, `80:14.0`).
  There is **no `usb_typec` class on this host at all**, so the port's Rp/PD behaviour lives
  entirely in firmware — not visible, not changeable from Linux, and not where the limit was.
  Empirically it is *not* capped at the USB 2.0 500 mA default.
- **The tablet's port is USB 2.0 only.** `&ssusb0` is `dr_mode="peripheral"` with
  `maximum-speed="high-speed"` and `u3phy0` has just `u2port0` — no SS lanes, so SS's
  900 mA default is off the table.
- **No CC/PD negotiation is happening.** The Type-C controller (`hynetek,husb311`, i2c-4 @
  0x4e) has no in-tree driver and answers I2C with `EBUSY`, so no CC Rd is driven and no PD
  request is made. The port runs without negotiation at all.
- **The real current ceiling is the charger's own register**: the `richtek,rt9467` on
  i2c-1 @ 0x5b. Mainline already has this driver
  (`drivers/power/supply/rt9467-charger.c`, CONFIG_CHARGER_RT9467) and it was the reference
  for every register/bit/scale used here.

## The actual bug, and the fix

Amazon's firmware left the RT9467's `IAICR` input-current register at the USB 2.0 default
of **500 mA** — below what the tablet draws while running. A software ceiling, in a chip
whose range is 100 mA … 3.25 A.

One register: `CHG_CTRL3` (0x03), `F_IAICR` in bits 2-7, scaled `100 mA + n*50 mA`.
3.0 A is `n = 0x3a` → reg `0xea`.

Applied at every boot by `sunstone-usb-power.service`, because **the RT9467's registers are
volatile** — a power-cycle really does put it back to `0x22`/500 mA, which the boot log
below shows happening.

## Evidence

A/B on the same cable and port, current measured with the chip's own ADC:

| IAICR | IBUS in | to battery | VBUS | `F_CHG_MIVR` / AICL |
|-------|---------|-----------|------|--------------------|
| 0.5 A | 500 mA | **63 mA** | 4.975 V | 0 / none |
| 3.0 A | 950 mA | **504 mA** | 4.85 V | 0 / none |

At 500 mA only 63 mA reached the cell — the rest went to the system load, so the tablet was
in permanent deficit. At 3.0 A it takes ~1 A and banks ~0.5 A. Steps of 1.0/1.8/2.5/3.0 A
were each stable, and an 8-core load never tripped MIVR or AICL.

Boot verification (owner power-cycle, 05:20):

```
05:20:06  Starting Sunstone USB input current limit (RT9467 charger)...
05:20:07  IAICR reg 0x03: 0x22 -> 0xea  (limit 3000 mA, was 500 mA)
05:20:07  CHG_STAT=0x60 (charging=1)  CHG_STATC=0xa0 (pwr_rdy=1 mivr=0)
```

After that boot: **IBUS 1300 mA at 4.78 V, 504 mA into the cell, battery 3765 mV and rising.**

15 W is the *ceiling we set*, not a measured draw — the tablet only takes what it needs
(~1.3 A). A true 3 A draw was never forced, so this cable+port at 3 A is untested; the two
VBUS points imply ~0.25 Ω of loop resistance and MIVR throttling near 2.5 A.

## Operating it

```bash
export ACM_DEV=/dev/ttyACM1          # the QinHeng dongle owns ttyACM0!
bash docs/lab/push-file.sh docs/lab/i2c.py /tmp/i2c.py 755
bash docs/lab/rsh.sh 'python3 /tmp/i2c.py rd 1 0x5b 0x03'      # expect: ea
bash docs/lab/rsh.sh 'python3 /tmp/i2c.py adc 1 0x5b vbat,vbus5,ibus,ibat'
bash docs/lab/rsh.sh 'journalctl -u sunstone-usb-power.service -b --no-pager | tail -4'
```

Override the ceiling with `SUNSTONE_USB_LIMIT_MA=1500` (valid 100-3250). The script only
ever raises the chip's own limit and the chip's MIVR + AICL hardware still throttle if the
source can't keep up, so it cannot over-current the port.

Boot with a **plain power-on**. Power + vol-down must not be used — MediaTek LK routes that
combo to Recovery, not fastboot.

## Not solved

1. **Charge current is still the vendor's 500 mA** (`F_ICHG`, reg 0x07), so the battery
   recovers at 0.5 A. Raising it (e.g. 1.5 A) is a battery/thermal decision that also buys
   a real test of whether this cable sustains >1 A. Not done — needs an explicit go-ahead.
2. **No genuine Type-C/PD negotiation** — `husb311` is undriven. This works because the
   host port applies VBUS unconditionally and the charger's software cap was the only
   limiter, *not* because anything was negotiated. A real implementation needs a `husb311`
   TCPM plus a PD policy; the vendor code for both is on disk
   (`docs/lab/sunstone-extract/unpacked/vendor_ramdisk/lib/modules/tcpc_husb311.ko`,
   `mtk_pd_adapter.ko`, the latter wanting a PD PHY and being a much bigger lift).
3. (Now tracked in `docs/ROADMAP.md`, "Battery and charging status in the OS".)
   **Bring up the in-tree `rt9467-charger` properly** (CONFIG_CHARGER_RT9467=m + a
   `richtek,rt9467` DT node) instead of poking the register: real telemetry and a writable
   `input_current_limit`, after which the register script becomes redundant. Needs a kernel
   build + flash. Caveat: the chip's BC1.2 detector shares D+/D- with the gadget, so its
   `USB_STATUS` reading is meaningless on a Type-C port and its probe would otherwise
   re-select 500 mA on its own.

## Files

| Path | What |
|---|---|
| `linux/rootfs/usr/local/bin/sunstone-usb-power.sh` | sets + verifies IAICR, logs to journal and `/var/log/sunstone-usb-power.log` |
| `linux/rootfs/etc/systemd/system/sunstone-usb-power.service` | oneshot, `WantedBy=multi-user.target`; re-applies every boot |
| `docs/lab/i2c.py` | read/write/ADC tool used for all of it; on the tablet at `/tmp/i2c.py` (tmpfs, gone after reboot) |
| `docs/lab/rsh.sh` | run a command on the tablet over the ACM console, strips OSC 3008 noise |
| `docs/lab/rt9467/baseline-dump.txt` | raw register dump from before any write, with annotations |
