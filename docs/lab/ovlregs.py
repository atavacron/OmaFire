#!/usr/bin/env python3
# ovlregs.py - read disp_ovl@1c000000 enable/interrupt registers through /dev/mem.
import mmap, os, struct, sys

OVL = 0x1C000000
fd = os.open("/dev/mem", os.O_RDONLY | os.O_SYNC)
m = mmap.mmap(fd, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ, offset=OVL)
r = lambda o: struct.unpack("<I", m[o:o + 4])[0]
n = int(sys.argv[1]) if len(sys.argv) > 1 else 1
for _ in range(n):
    print("OVL EN=%#x INTEN=%#x INTSTA=%#x STA=%#x" % (r(0x0C), r(0x04), r(0x08), r(0x00)))
