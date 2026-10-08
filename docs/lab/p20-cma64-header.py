#!/usr/bin/env python3
"""Patch p20 boot header cmdline += ' cma=64M'. Header page only."""
import sys
from pathlib import Path

DEV = Path("/dev/mmcblk0p20")
PAGE = 4096
OFF, CLEN = 44, 1536
ADD = b" cma=64M"
EXPECT_PREFIX = b"bootopt=64S3,32N2,64N2 console=tty0 console=ttyGS0,115200n8"


def main() -> int:
    size = DEV.stat().st_size if False else None
    hdr = bytearray(DEV.read_bytes()[:PAGE] if False else b"")
    with open(DEV, "rb") as f:
        hdr = bytearray(f.read(PAGE))
    if hdr[:8] != b"ANDROID!":
        print("bad magic", hdr[:8])
        return 1
    cmd = bytes(hdr[OFF:OFF + CLEN]).split(b"\x00", 1)[0]
    print("BEFORE", cmd.decode())
    if b"cma=" in cmd:
        print("already has cma=")
        return 1
    if not cmd.startswith(EXPECT_PREFIX):
        print("cmdline prefix mismatch")
        return 1
    new = cmd + ADD
    if len(new) >= CLEN:
        print("overflow")
        return 1
    hdr[OFF:OFF + CLEN] = new + b"\x00" * (CLEN - len(new))
    with open(DEV, "r+b") as f:
        f.write(hdr)
        f.flush()
    with open(DEV, "rb") as f:
        back = f.read(PAGE)
    got = back[OFF:OFF + CLEN].split(b"\x00", 1)[0]
    print("AFTER", got.decode())
    if got != new:
        print("readback mismatch")
        return 1
    if back[:OFF] != bytes(hdr[:OFF]) or back[OFF + CLEN:] != bytes(hdr[OFF + CLEN:]):
        print("header outside cmdline mutated")
        return 1
    print("P20_CMDLINE_OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
