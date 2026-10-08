#!/usr/bin/env python3
"""Does the CTP actually report on touch? Reads /dev/input/event* while sampling the CTP IRQ count.

prints every input event decoded, plus a heartbeat with the hid-over-i2c IRQ count, so a tap either
moves the IRQ counter (controller alive -> the blocker is framing) or it does not (controller not
app-ready -> the blocker is the vendor init/firmware).

usage: ctp_tapcheck.py [seconds] [eventN ...]

With no event numbers, watches event0-2 (the raw CTP nodes). Pass e.g. `event3` to watch
sunstone_mt_fix's republished node instead - after that module grabs the CTP, event0 is
deliberately silent, so a capture on it proves nothing.
"""
import os, select, struct, sys, time

EVENT = struct.Struct('llHHi')  # 24 bytes on 64-bit: timeval + type + code + value
NAMES = {0: 'SYN', 1: 'KEY', 3: 'ABS', 4: 'MSC'}


def ctp_irq():
    try:
        for line in open('/proc/interrupts'):
            if 'hid-over-i2c' in line:
                return int(line.split(':')[0].strip()), int(line.split(':')[1].split()[0])
    except OSError:
        pass
    return -1, -1


def main():
    secs = float(sys.argv[1]) if len(sys.argv) > 1 else 25.0
    want = sys.argv[2:]
    paths = ['/dev/input/' + w for w in want] if want else [
        p for p in ('/dev/input/event0', '/dev/input/event1', '/dev/input/event2')
        if os.path.exists(p)]
    paths = [p for p in paths if os.path.exists(p)]
    print('inputs=%s irq=%s' % (paths, ctp_irq()), flush=True)
    if not paths:
        return
    fds = {os.open(p, os.O_RDONLY | os.O_NONBLOCK): p for p in paths}
    for fd, p in fds.items():
        print('  %s: %s' % (p, open('/sys/class/input/%s/device/name' % os.path.basename(p)).read().strip()), flush=True)

    ev = 0
    seen = {}
    t_end = time.time() + secs
    t_hb = time.time() + 5.0
    while time.time() < t_end:
        r, _, _ = select.select(list(fds), [], [], 0.2)
        for fd in r:
            try:
                data = os.read(fd, EVENT.size * 64)
            except BlockingIOError:
                continue
            for i in range(0, len(data) - EVENT.size + 1, EVENT.size):
                s, us, typ, code, val = EVENT.unpack_from(data, i)
                ev += 1
                key = (typ, code)
                seen[key] = seen.get(key, 0) + 1
                print('[%.2f] %s type=%d code=%d value=%d'
                      % (time.time() % 1000, fds[fd], typ, code, val), flush=True)
        if time.time() > t_hb:
            print('[%.2f] heartbeat events=%d irq=%s' % (time.time() % 1000, ev, ctp_irq()), flush=True)
            t_hb = time.time() + 5.0
    print('end events=%d irq=%s distinct=%s' % (ev, ctp_irq(), sorted(seen.items())), flush=True)
    for fd in fds:
        os.close(fd)


main()
