#!/usr/bin/env python3
"""Sample gpio-5/gpio-6 and VRF18 while forcing a bind of i2c_hid_of on 0-0001.

Why this proves what we need: i2c-hid-of.c's power_up order is
    regulator_bulk_enable(vdd, vddl)      <- VRF18 must go ON
    msleep(post-power-on-delay-ms)        <- 50 ms, from this node's DT (0x32)
    gpiod_set_value_cansleep(reset, 0)    <- logical 0 == physical HIGH under GPIO_ACTIVE_LOW
    msleep(post-reset-deassert-delay-ms)
and only then does __i2c_hid_core_probe() read the HID descriptor.  So if attempt 3's two DT
changes take effect, VRF18 reads enabled and gpio-5 reads `out hi` DURING the probe -- and both
revert on the power_down that a failed probe performs.
"""
import threading
import time

GPIO = "/sys/kernel/debug/gpio"
REG = "/sys/kernel/debug/regulator/regulator_summary"
BIND = "/sys/bus/i2c/drivers/i2c_hid_of/bind"


def gline(name):
    try:
        with open(GPIO) as f:
            for l in f:
                if l.lstrip().startswith(name + " "):
                    return l.split(")")[-1].strip()
    except OSError as e:
        return "ERR%d" % e.errno
    return "?"


def vrf18():
    try:
        with open(REG) as f:
            for l in f:
                if l.strip().startswith("VRF18"):
                    p = l.split()
                    return "use%s/open%s" % (p[1], p[2])
    except OSError as e:
        return "ERR%d" % e.errno
    return "?"


def snap():
    return (gline("gpio-5"), gline("gpio-6"), vrf18())


res = {}


def do_bind():
    try:
        with open(BIND, "w") as f:
            f.write("0-0001\n")
        res["rc"] = 0
    except OSError as e:
        res["rc"] = e.errno
        res["msg"] = e.strerror


t0 = time.time()
before = snap()
t = threading.Thread(target=do_bind)
t.start()
seen = []
n = 0
while True:
    s = snap()
    n += 1
    if not seen or seen[-1][1] != s:
        seen.append((round((time.time() - t0) * 1000), s))
    if not t.is_alive():
        break
    if n > 500000:
        break
t.join()
for _ in range(200):
    s = snap()
    if seen[-1][1] != s:
        seen.append((round((time.time() - t0) * 1000), s))

print("before  gpio-5=%-5s gpio-6=%-5s VRF18=%s" % before)
print("samples=%d  bind=%s" % (n, res))
for ms, (a, b, c) in seen:
    print("  t=%5dms  gpio-5=%-5s gpio-6=%-5s VRF18=%s" % (ms, a, b, c))
