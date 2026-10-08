#!/usr/bin/env python3
"""Raw read of the CTP input register on /dev/i2c-0 addr 0x01 - bypasses the i2c-hid framing.

Builds one flat buffer [i2c_rdwr_ioctl_data | i2c_msg | data] so every pointer the kernel
dereferences lives inside the same writable bytearray. Python's fcntl.ioctl() will not accept a
raw int address above 2^31 (OverflowError), and a packed 'QQ' string arg was rejected with EINVAL
(the kernel saw nmsgs == 0), so the arg is the bytearray itself.
"""
import ctypes, fcntl, os, struct, sys, time

I2C_RDWR = 0x0707
I2C_FUNCS = 0x0705
I2C_M_RD = 0x0001


def read_addr(fd, addr, n):
    raw = bytearray(32 + n)
    abase = ctypes.addressof(ctypes.c_char.from_buffer(raw))
    struct.pack_into('QQ', raw, 0, abase + 16, 1)          # {msgs*, nmsgs(u32)+pad}
    struct.pack_into('HHH', raw, 16, addr, I2C_M_RD, n)    # struct i2c_msg (+2 pad)
    struct.pack_into('Q', raw, 24, abase + 32)             # msg.buf
    try:
        fcntl.ioctl(fd, I2C_RDWR, raw)
    except OSError as e:
        return None, e
    return bytes(raw[32:32 + n]), None


def irqcount():
    try:
        for line in open('/proc/interrupts'):
            if 'hid-over-i2c' in line:
                return int(line.split(':')[1].split()[0])
    except OSError:
        pass
    return -1


def main():
    bus = int(sys.argv[1]) if len(sys.argv) > 1 else 0
    addr = int(sys.argv[2], 0) if len(sys.argv) > 2 else 0x01
    n = int(sys.argv[3]) if len(sys.argv) > 3 else 79
    reps = int(sys.argv[4]) if len(sys.argv) > 4 else 5
    delay = float(sys.argv[5]) if len(sys.argv) > 5 else 0.4

    fd = os.open('/dev/i2c-%d' % bus, os.O_RDWR)
    funcs = struct.unpack('Q', fcntl.ioctl(fd, I2C_FUNCS, struct.pack('Q', 0)))[0]
    print('bus=%d addr=0x%02x n=%d reps=%d funcs=0x%x irq0=%d'
          % (bus, addr, n, reps, funcs, irqcount()), flush=True)
    for i in range(reps):
        t0 = time.time()
        data, err = read_addr(fd, addr, n)
        if data is None:
            print('#%d T=%.2f irq=%d ERR %s' % (i, t0 % 1000, irqcount(), err), flush=True)
        else:
            nz = sum(1 for b in data if b)
            print('#%d T=%.2f irq=%d nz=%d %s' % (i, t0 % 1000, irqcount(), nz, data.hex()),
                  flush=True)
        time.sleep(delay)
    os.close(fd)


main()
