#!/usr/bin/env python3
"""Dump a evdev device's capabilities: key bits, abs bits and per-axis absinfo.

usage: evdev-caps.py /dev/input/eventN

Exists because "libinput bug: missing tablet capabilities: resolution" is only
actionable if you can see whether the axis resolution actually reached userspace -
the kernel and udev can silently drop it.
"""
import fcntl
import os
import struct
import sys

# Requests go out as hex STRINGS on purpose: CPython rewrites the size field of an
# integer request to len(buffer), and passing the fully built number as a string skips
# that. Getting this wrong shows up as EINVAL from every capability ioctl.
def _ioc(direction, typ, nr, size):
    return (direction << 30) | (size << 16) | (typ << 8) | nr


EVIOCGBIT = lambda ev, length: _ioc(2, ord("E"), ev, length)
EVIOCGABS = lambda code: _ioc(2, ord("E"), 0x40 + code, 24)
EVIOCGNAME = _ioc(2, ord("E"), 0x06, 256)

EV = {0: 'SYN', 1: 'KEY', 2: 'REL', 3: 'ABS', 4: 'MSC', 5: 'SW', 17: 'LED', 18: 'SND'}
BITS = {0: 96, 1: 96, 2: 96, 3: 96, 4: 96, 5: 96, 17: 96, 18: 96}


def bits(fd, ev, length):
    buf = bytearray(length)
    fcntl.ioctl(fd, EVIOCGBIT(ev, length), buf)
    out = []
    for i in range(length * 8):
        if buf[i // 8] >> (i % 8) & 1:
            out.append(i)
    return out


def main():
    path = sys.argv[1]
    fd = os.open(path, os.O_RDONLY)
    try:
        name = bytearray(256)
        fcntl.ioctl(fd, EVIOCGNAME, name)
        print("%s: %s" % (path, name.split(b'\0')[0].decode(errors='replace')))
        for ev in (0, 1, 2, 3, 4, 17, 18):
            try:
                bs = bits(fd, ev, 16)
            except OSError as e:
                # the kernel answers EINVAL for an event type this device has
                # never heard of; that is information, not a failure
                print("  EV_%-4s <%s>" % (EV.get(ev, ev), e.strerror))
                continue
            if bs:
                print("  EV_%-4s %s" % (EV.get(ev, ev), bs))
        for code in bits(fd, 3, 16):
            buf = bytearray(24)
            try:
                fcntl.ioctl(fd, EVIOCGABS(code), buf)
            except OSError as e:
                print("  ABS_%-3d ioctl failed: %s" % (code, e))
                continue
            v, mn, mx, fz, fl, res = struct.unpack('6i', bytes(buf))
            print("  ABS_%-3d min=%-6d max=%-6d fuzz=%-3d flat=%-3d resolution=%d"
                  % (code, mn, mx, fz, fl, res))
    finally:
        os.close(fd)


main()
