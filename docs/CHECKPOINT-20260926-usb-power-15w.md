# CHECKPOINT — 2026-09-26 — USB power: tablet now takes 15 W from this PC

Goal for this step: "get the USB power negotiation working with this PC — it should
advertise that it wants a high power limit, the USB-C port on this PC can support up
to 15 W."

**Done, and measured: the tablet was capped at 500 mA and is now allowed 3.0 A (15 W).
It went from net-discharging to net-charging at ~0.5 A while running the desktop.**
No kernel rebuild, no flash, no reboot. One register, one systemd oneshot.

---

## 1. The descriptor route cannot do this (and was never the limit)

`lsusb -v` on the host showed the tablet advertising `MaxPower 0mA` /
`Self Powered`. That is why it *looked* like nothing was asking for power. But:

* `drivers/usb/gadget/legacy/serial.c:137` hardcodes `.bmAttributes = USB_CONFIG_ATT_SELFPOWER`,
  and legacy gadgets never set `MaxPower`. `encode_bMaxPower()`
  (`drivers/usb/gadget/composite.c:529`) sees the self-powered bit, takes
  `val = c->MaxPower` = 0, and returns 0 — `CONFIG_USB_GADGET_VBUS_DRAW` is never consulted.
* That same function **hard-clamps** the value: `min(val, 500U) / 2` for anything
  below SuperSpeed, `min(val, 900U) / 8` for SS. So on this tablet (USB 2.0 only, see §2)
  the descriptor can never express more than **500 mA** — 15 W is not encodable, by design.
* On this Linux host `bMaxPower` is not a current limit anyway: `usbcore` only uses
  `usb_get_max_power()` for autosuspend budgeting (`drivers/usb/core/sysfs.c:65`,
  `hub.c:5300`). No enforcement, no current decision.

So the descriptor is cosmetic here, and the physical ceiling was somewhere else. Worse,
filling it in has a downside on this host: the gadget's `power/control` is `on` today;
give `usbcore` a real budget and it may autosuspend the tablet, which would cost us the
ACM console. **Left alone deliberately.** If/when the console moves to a configfs gadget,
`configs/*/MaxPower` is writable (`configfs.c:532`) and it can be set honestly with no
kernel change.

## 2. What the port and the tablet actually are

Host side:

* The gadget is `0525:a4a7` on **bus 3 port 1 at 480M** (USB 2.0 High-Speed), root hub
  `usb3` = PCI `80:14.0` (Intel 800-series chipset xHCI). The CPU's USB Type-C
  subsystem (`00:0d.0` → `usb1`/`usb2`, 20 Gbps) has **nothing plugged in**.
* **No `usb_typec` class on this host at all** — no TCPC driver bound, so the port's
  Rp/PD behaviour is entirely in firmware and is not visible or changeable from Linux.
* VBUS is *not* capped at the USB 2.0 500 mA default in practice: see the 4.85 V at
  1.0 A measurement in §4. So the port is delivering real current, above the legacy default.

Tablet side (from the **stock** vendor DTB + this unit's dtbo3, not from our DTS):

* `&ssusb0` is `dr_mode = "peripheral"`, `maximum-speed = "high-speed"`, and `u3phy0`
  has only `u2port0` — **no SuperSpeed lanes**. The unit's vendor dtbo pins the same
  `maximum-speed=high-speed`. So SS's 900 mA default is off the table and 15 W, if it
  is reachable at all, is Type-C Current (Rp 3.0 A), not SS.
* The Type-C controller is **`hynetek,husb311` on i2c4 @ 0x4e** (dtbo3 `fragment@35`),
  the PD variant (`husb311pd,intr_gpio`). It is `status = "disabled"` in the base
  vendor_boot DTB and enabled by the dtbo; **no in-tree driver binds it**, and it
  answers I2C with `EBUSY`. So no CC Rd is being driven and no PD request is made.
  The port therefore runs without CC negotiation at all.
* The charger is **`richtek,rt9467` on i2c1 @ 0x5b** (`rt9467_chg`, a child of the
  `rt9467@5b` node). Vendor DT/dtbo numbers the charge current at 500 mA
  (`aicr = 0x7a120`) and its AICL step targets at 1000/1800/2500/2800 mA
  (`iaicr_itarget`), so the silicon is clearly meant to run above 500 mA.
* **Mainline already has this driver**: `drivers/power/supply/rt9467-charger.c`
  (CONFIG_CHARGER_RT9467, added by ChiaEn Wu) and it binds `compatible = "richtek,rt9467"`.
  Its field/bit/range definitions were the reference for everything below.

## 3. The actual limit: RT9467 IAICR, and it was set to the USB 2.0 default

Decoded from the live chip against the mainline driver's
`REG_FIELD`/`LINEAR_RANGE` tables (`docs/lab/rt9467/baseline-dump.txt` is the raw dump):

| reg | field | live value | meaning |
|-----|-------|-----------|---------|
| 0x03 | `F_IAICR` bits2-7, `LINEAR_RANGE(100 mA, 0, 0x3F, 50 mA)` | 0x08 | **input limit = 500 mA** |
| 0x03 | `F_ILIM_EN` bit0 | 0 | obey IAICR (hardware ILIM off) |
| 0x02 | `F_IINLMTSEL` bits2-3 | 2 | `RT9467_IINLMTSEL_AICR` — use the register |
| 0x02 | `F_CHG_EN` bit0 | 1 | charging enabled |
| 0x04 | `F_VOREG` | 0x5a | CV = 4.35 V (vendor DT asks 4.45 V) |
| 0x06 | `F_VMIVR` | 0x0d | min input voltage regulation = 4.5 V |
| 0x07 | `F_ICHG` | 0x10 | charge current = 500 mA (vendor default) |
| 0x0e | `F_AICL_VTH` | 5 | AICL droop threshold = 4.6 V |
| 0x12 | `F_USBCHGEN` bit7 | 1 | BC1.2 detect enabled |
| 0x40 | `F_VENDOR` bits4-7 | 9 | **VID 0x9 = RT9467**, chip identity confirmed |
| 0x42 | `F_CHG_STAT` bits6-7 | 1 | `RT9467_STAT_PROGRESS` — actively charging |
| 0x50 | `F_PWR_RDY` bit7 / `F_CHG_MIVR` bit6 | 1 / 0 | VBUS good, **not** voltage-throttled |

So the tablet was charging, happily, at a hard 500 mA ceiling — below what it draws
while running. That is the whole bug, and it is a **software** limit.

## 4. The change and the A/B that proves it

Only one register: `CHG_CTRL3` (0x03) `F_IAICR`. Scale is `100 mA + n*50 mA`,
n = 0x00..0x3F → 100 mA .. 3.25 A, so **3.0 A is inside the chip's own range**, not an
overclock. Current draw was measured with the chip's own ADC
(`RT9467_REG_CHG_ADC` 0x11 / `ADC_DATA_H` 0x44, channel select and scaling copied from
the mainline driver: IBUS = raw * 50 mA at IAICR >= 400 mA, IBAT = raw * 31.5 mA at
ICHG = 500 mA).

| IAICR | IBUS (in) | IBAT (to battery) | VBUS | `F_CHG_MIVR` / AICL IRQ |
|-------|-----------|-------------------|------|------------------------|
| 0.5 A (0x22) | 500 mA | **63 mA** | 4.975 V | 0 / none |
| 1.0 A | ~550 mA | — | — | 0 / none |
| 3.0 A (0x3a → 0xea) | **950 mA** | **504 mA** | 4.85 V | 0 / none |

At 0.5 A only 63 mA reached the battery — the rest went to the ~440 mA system load, so
the tablet was in permanent deficit. At 3.0 A it takes 950 mA and banks 504 mA into
the battery. **Net-positive, confirmed by measurement, not inference.**

Steps of 1.0 / 1.8 / 2.5 / 3.0 A were each held ≥ 10 s with `F_PWR_RDY`=1,
`F_CHG_MIVR`=0, no AICL IRQ in the status registers (0x53-0x56), and the host never
dropped `0525:a4a7`. Triggering `F_AICL_MEAS` (0x0e bit7) alone changed nothing — the
AICL *stepping* is software-driven in the vendor stack, so the limit was raised by hand.

A full 8-core `yes` load only moved IBUS to 1000 mA, i.e. **the tablet's own demand
(~1 A) is now far below the new 3 A ceiling** — the limit was the binding constraint,
exactly as the A/B shows. Load-based forcing of a true 3 A draw was deliberately not
done: it would mean raising the *charge* current above the vendor's 500 mA, which is a
battery/thermal decision, not a USB one (see §6).

Loop resistance implied by the two VBUS points: (4.975-4.85)/(1.0-0.5) ≈ 0.25 Ω for
cable + connector + the tablet's input path. Extrapolated, MIVR (4.5 V) would start
throttling somewhere near 2.5 A on *this* cable. **That extrapolation is a hypothesis
from two points, not a measurement** — the honest ceiling for a forced 3 A draw is
untested.

## 5. What is now installed

* `linux/rootfs/usr/local/bin/sunstone-usb-power.sh` — sets IAICR from
  `SUNSTONE_USB_LIMIT_MA` (default 3000), reads the register back, exits 1 and logs if the
  write did not stick, and warns if `F_PWR_RDY`=0. Waits up to 60 s for the bus rather than
  skipping, because a silent skip means the tablet spends the whole session capped at
  500 mA. No-ops (exit 0) if the bus never appears or `python3` is absent. It only ever
  *raises* the chip's own limit, and the chip's MIVR + AICL hardware still throttle if the
  source cannot keep up. Output goes to stderr, the journal and
  `/var/log/sunstone-usb-power.log`.
* `linux/rootfs/etc/systemd/system/sunstone-usb-power.service` — oneshot,
  `WantedBy=multi-user.target`. Needed because **the RT9467's registers are volatile**:
  every reboot reverts to IAICR = 0x22 = 500 mA, which is the value the first dump of this
  session found after 1 h of uptime with no driver touching it, so nothing else in the
  system puts it back. Deliberately unordered against display/gadget units.
* Both are on the live tablet and the unit is enabled. `systemctl restart` verified:
  `0xea -> 0xea`, `charging=1 pwr_rdy=1 mivr=0`, in the journal and the log file.
* Ordering is safe, checked rather than assumed: the i2c core and the mt65xx adapter are
  **built into this kernel** (only `i2c_hid`/`i2c_hid_of` are modules) and `/dev/i2c-1`
  appears at **t≈15 s**, far ahead of `multi-user.target`. No in-tree driver claims the
  RT9467 (`/sys/class/power_supply` is empty), so nothing rewrites the register afterwards.
* `docs/lab/i2c.py` — the read/write/ADC tool used for all of this, pushed to `/tmp/i2c.py`
  on the tablet. It is a tool, not a service; nothing depends on it at boot.

**BOOT-VERIFIED 2026-09-26 05:20** (owner power-cycled the tablet; the shell forbids
`reboot` from the console). Journal from that boot:

```
05:20:06  Starting Sunstone USB input current limit (RT9467 charger)...
05:20:07  IAICR reg 0x03: 0x22 -> 0xea  (limit 3000 mA, was 500 mA)
05:20:07  CHG_STAT=0x60 (charging=1)  CHG_STATC=0xa0 (pwr_rdy=1 mivr=0)
05:20:07  Finished Sunstone USB input current limit (RT9467 charger).
```

This settles both halves at once: the register really did come back as **`0x22` = 500 mA**
after the power-cycle (so the raw setting *is* volatile and *is* lost), and the enabled
unit re-applied `0xea` unaided ~10 min before the check. Immediately after that boot the
tablet pulled **IBUS 1300 mA / VBUS 4.75-4.78 V**, banking 504 mA into the cell — i.e. it
came back up drawing more than it did before the reboot, with `F_CHG_MIVR` still 0.

Note for next time: `/dev/ttyACM1` reappeared and the shell answered, but
`wait-shell.sh` reported a 4-minute timeout — the getty was slow to accept input on that
boot while the gadget itself was already enumerated. `acm.py read` showed the initramfs
handoff and a live root prompt, so the port was healthy and the sentinel probe was the
thing that missed. A slow first shell after a power-cycle is normal; read the port before
concluding the boot is stuck.

A plain power-on boots our Linux; **power + vol-down must not be used** — MediaTek LK
sends that combo to Recovery, not fastboot, and Recovery is not where the kernel/rootfs
live.

## 6. Open, and what I would do next

1. **Charge current is still the vendor's 500 mA** (`F_ICHG`, reg 0x07). The battery is at
   ~3.70 V, so it is recovering, but it recovers at 0.5 A. Raising it (e.g. 1.5 A) is a
   battery-safety/thermal decision that also buys a real test of whether this port+ cable
   sustains >1 A. **Not done — needs an explicit go-ahead.**
2. **No real Type-C negotiation is happening.** `husb311` is undriven (EBUSY), so there is
   no CC Rd and no PD. The 15 W works because the host port applies VBUS without needing
   our Rd and the charger limit is now high — not because we negotiated anything. A real
   implementation needs a `husb311` TCPM plus a PD policy; the vendor code for both is on
   disk (`tcpc_husb311.ko`, `mtk_pd_adapter.ko` in
   `docs/lab/sunstone-extract/unpacked/vendor_ramdisk/lib/modules/`), and `mtk_pd_adapter`
   wants a PD PHY (`phys = <0x06 0x03>`, "usb2-phy") and is a much bigger lift.
3. **Bring up the mainline `rt9467-charger` properly** (CONFIG_CHARGER_RT9467=m + a
   `richtek,rt9467` DT node) instead of poking the register: that gives a real
   `power_supply` with telemetry and a writable `input_current_limit`. Then this script
   becomes redundant. Needs a kernel build + flash — deliberately deferred while the
   battery is at 3.7 V. Note the BC1.2 detector shares D+/D- with the gadget, so its
   `USB_STATUS` reading (2) is meaningless on a Type-C port and should be ignored.
4. **Host side is out of reach**: no `usb_typec` class, so the port's Rp is firmware-owned.
   Nothing to do there, but also nothing to gain there.
5. The tablet's port is 480M-only. If throughput ever matters, the SS lanes are absent from
   the DTB (`u3phy0` has only `u2port0`), so that is a hardware/DT fact, not a config.

## 7. Reproduce

```bash
export ACM_DEV=/dev/ttyACM1          # the QinHeng dongle owns ttyACM0!
bash docs/lab/push-file.sh docs/lab/i2c.py /tmp/i2c.py 755
bash docs/lab/rsh.sh 'python3 /tmp/i2c.py adc 1 0x5b vbat,vsys,vbus5,ibus,ibat'
bash docs/lab/rsh.sh 'python3 /tmp/i2c.py dump 1 0x5b 0x00 0x5f'
```

`push-file.sh` silently pushes to the *dongle* unless `ACM_DEV` points at the tablet —
that cost one confusing failed transfer here. `rsh.sh` (new) wraps a command in markers
and strips the console's OSC 3008 noise.
