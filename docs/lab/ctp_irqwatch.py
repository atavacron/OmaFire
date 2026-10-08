#!/usr/bin/env python3
"""Event-driven capture of the CTP input register.

Polls /proc/interrupts for the mt-eint lines; the moment a counter moves it reads the CTP's input
register (plain i2c read, exactly what i2c_hid_get_input does) and prints the raw bytes. Runs with
the i2c-hid stack unbound so nothing else consumes the report.

usage: ctp_irqwatch.py [seconds] [bus] [addr] [nbytes]
"""
import ctypes, fcntl, os, struct, sys, time

I2C_RDWR = 0x0707
I2C_M_RD = 0x0001


def read_addr(fd, addr, n):
    raw = bytearray(32 + n)
    abase = ctypes.addressof(ctypes.c_char.from_buffer(raw))
    struct.pack_into('QQ', raw, 0, abase + 16, 1)
    struct.pack_into('HHH', raw, 16, addr, I2C_M_RD, n)
    struct.pack_into('Q', raw, 24, abase + 32)
    try:
        fcntl.ioctl(fd, I2C_RDWR, raw)
    except OSError as e:
        return None, e
    return bytes(raw[32:32 + n]), None


def eint():
    out = {}
    for line in open('/proc/interrupts'):
        if 'mt-eint' in line:
            irq = int(line.split(':')[0].strip())
            out[irq] = (int(line.split(':')[1].split()[0]), line.split()[-1])
    return out


def main():
    secs = float(sys.argv[1]) if len(sys.argv) > 1 else 30.0
    bus = int(sys.argv[2]) if len(sys.argv) > 2 else 0
    addr = int(sys.argv[3], 0) if len(sys.argv) > 3 else 0x01
    n = int(sys.argv[4]) if len(sys.argv) > 4 else 79

    fd = os.open('/dev/i2c-%d' % bus, os.O_RDWR)
    prev = eint()
    print('start eint=%s window=%.0fs' % (prev, secs), flush=True)
    t_end = time.time() + secs
    t_hb = time.time() + 5.0
    reads = 0
    while time.time() < t_end:
        cur = eint()
        moved = {k: (cur[k][0] - prev[k][0], cur[k][1]) for k in cur if k in prev and cur[k][0] > prev[k][0]}
        for irq, (delta, name) in moved.items():
            data, err = read_addr(fd, addr, n)
            reads += 1
            if data is None:
                print('[%.2f] irq%d+%d %s ERR %s' % (time.time() % 1000, irq, delta, name, err), flush=True)
            else:
                nz = sum(1 for b in data if b)
                print('[%.2f] irq%d+%d %s nz=%d %s'
                      % (time.time() % 1000, irq, delta, name, nz, data.hex()), flush=True)
        prev = cur
        if time.time() > t_hb:
            print('[%.2f] heartbeat eint=%s reads=%d' % (time.time() % 1000, cur, reads), flush=True)
            t_hb = time.time() + 5.0
        time.sleep(0.02)
    print('end eint=%s reads=%d' % (eint(), reads), flush=True)
    os.close(fd)


main()
