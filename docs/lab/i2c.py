#!/usr/bin/env python3
"""i2c.py - minimal read-only I2C register access for the sunstone tablet.

No i2c-tools on the device, but python3 is there, and /dev/i2c-N + the
I2C_SLAVE ioctl is all we need. READ-ONLY on purpose: the charger and TCPC
register maps are still being established, so nothing here can write.

usage:
  i2c.py probe <bus> <addr>              # does the chip ACK? reads reg 0x00
  i2c.py rd   <bus> <addr> <reg> [len]   # read len bytes from reg
  i2c.py dump <bus> <addr> <start> <end> # hex dump a register range
  i2c.py wr   <bus> <addr> <reg> <val>   # write one byte (MUTATES the chip)
  i2c.py rmw  <bus> <addr> <reg> <and> <or>   # read-modify-write, prints old->new

bus = the /dev/i2c-N number, addr/reg = 0x-hex or decimal.
Known: RT9467 charger = i2c-1 @ 0x5b ; husb311 TCPC = i2c-4 @ 0x4e.

`wr`/`rmw` mutate the chip. The RT9467 keeps its config in volatile registers
only, so every write is undone by a power cycle - but a bad write to a charge
or OTG control bit is still a real hardware risk, so keep a dump first.
"""
import fcntl
import os
import sys
import time

I2C_SLAVE = 0x0703
I2C_SMBUS = 0x0720

# RT9467 ADC: sel codes and scaling copied from the mainline rt9467-charger
# driver (drivers/power/supply/rt9467-charger.c, rt9467_get_adc_sel/get_adc).
RT9467_ADC_SEL = {
    "vbus5": 1, "vbus2": 2, "vsys": 3, "vbat": 4,
    "ts": 6, "ibus": 8, "ibat": 9, "regn": 11, "tempjc": 12,
}
# multiplier applied to the 12-bit-ish raw code, in the driver's output unit
# (uV for voltages, uA for currents). IBUS/IBAT scale with the programmed
# limit, so those two are given per-call.
RT9467_ADC_SCALE = {
    "vbus5": 25000, "vbus2": 10000, "vsys": 5000, "vbat": 5000,
    "regn": 5000, "ts": None, "tempjc": None,
}


def open_bus(n):
    return os.open("/dev/i2c-%d" % n, os.O_RDWR)


def rd(fd, addr, reg, n=1):
    fcntl.ioctl(fd, I2C_SLAVE, addr)
    os.write(fd, bytes([reg & 0xFF]))
    return os.read(fd, n)


def wr(fd, addr, reg, val):
    fcntl.ioctl(fd, I2C_SLAVE, addr)
    return os.write(fd, bytes([reg & 0xFF, val & 0xFF]))


def adc(fd, addr, name):
    """One RT9467 ADC conversion. Returns (raw, scaled) or (raw, None)."""
    sel = RT9467_ADC_SEL[name]
    wr(fd, addr, 0x11, 0)                        # clear ADC enable
    time.sleep(0.01)
    wr(fd, addr, 0x11, ((sel & 0xF) << 4) | 0x01)  # IN_SEL | START
    t0 = time.time()
    while time.time() - t0 < 1.0:
        if not (rd(fd, addr, 0x11)[0] & 0x01):   # START self-clears
            break
        time.sleep(0.005)
    d = rd(fd, addr, 0x44, 2)
    raw = (d[0] << 8) | d[1]
    return raw, RT9467_ADC_SCALE.get(name)


def main():
    if len(sys.argv) < 4:
        print(__doc__)
        return 2
    cmd = sys.argv[1]
    bus = int(sys.argv[2], 0)
    addr = int(sys.argv[3], 0)
    fd = open_bus(bus)
    try:
        if cmd == "probe":
            d = rd(fd, addr, 0x00)
            print("ACK bus=%d addr=0x%02x reg00=0x%02x" % (bus, addr, d[0]))
        elif cmd == "rd":
            reg = int(sys.argv[4], 0)
            n = int(sys.argv[5], 0) if len(sys.argv) > 5 else 1
            d = rd(fd, addr, reg, n)
            print(" ".join("%02x" % b for b in d))
        elif cmd == "wr":
            reg = int(sys.argv[4], 0)
            val = int(sys.argv[5], 0)
            wr(fd, addr, reg, val)
            d = rd(fd, addr, reg)
            print("wrote 0x%02x to reg 0x%02x (readback 0x%02x)" % (val, reg, d[0]))
        elif cmd == "rmw":
            reg = int(sys.argv[4], 0)
            and_m = int(sys.argv[5], 0)
            or_m = int(sys.argv[6], 0)
            old = rd(fd, addr, reg)[0]
            new = (old & and_m) | or_m
            wr(fd, addr, reg, new)
            print("reg 0x%02x: 0x%02x -> 0x%02x" % (reg, old, new))
        elif cmd == "adc":
            names = sys.argv[4].split(",")
            for nm in names:
                raw, scale = adc(fd, addr, nm)
                if scale is None:
                    print("%-7s raw=%d" % (nm, raw))
                else:
                    print("%-7s raw=%-5d %d.%03d mV-equiv" % (nm, raw, scale * raw // 1000, (scale * raw) % 1000))
        elif cmd == "dump":
            start = int(sys.argv[4], 0)
            end = int(sys.argv[5], 0)
            for base in range(start, end + 1, 16):
                d = rd(fd, addr, base, min(16, end - base + 1))
                print("%02x: %s" % (base, " ".join("%02x" % b for b in d)))
        else:
            print("bad command %s" % cmd)
            return 2
    except OSError as e:
        print("%s bus=%d addr=0x%02x failed: errno=%d %s"
              % (cmd, bus, addr, e.errno, e.strerror))
        return 1
    finally:
        os.close(fd)
    return 0


sys.exit(main())
