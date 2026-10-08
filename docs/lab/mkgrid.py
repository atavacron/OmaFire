"""Write a 2000x1200 linearity test card: ten 200 px colour bands, a thin line every
100 px, and a thick black line at x = 1000. Shown 1:1 full screen, every band should
be the same width on the glass.

    python3 mkgrid.py grid.png
"""
import struct, sys, zlib

W, H = 2000, 1200
BANDS = [(220, 40, 40), (40, 180, 40), (40, 80, 220), (230, 200, 30), (240, 240, 240),
         (200, 60, 200), (30, 200, 200), (240, 130, 30), (120, 120, 120), (250, 250, 120)]


def pixel(x):
    if 996 <= x < 1004:
        return (0, 0, 0)
    if x % 100 < 2:
        return (0, 0, 0)
    return BANDS[x // 200]


row = b"\x00" + b"".join(bytes(pixel(x)) for x in range(W))
raw = row * H


def chunk(kind, data):
    return (struct.pack(">I", len(data)) + kind + data
            + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF))


png = (b"\x89PNG\r\n\x1a\n"
       + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 2, 0, 0, 0))
       + chunk(b"IDAT", zlib.compress(raw, 9))
       + chunk(b"IEND", b""))
open(sys.argv[1], "wb").write(png)
