#!/usr/bin/env python3
"""Full-screen /dev/fb0 oracle: ten 120px bands labelled 1..9,0 (7-segment digits) + corner markers.

Correct scanout (portrait 1200x2000, as the compositor draws it):
    bands 1 2 3 4 5 6 7 8 9 0   left -> right, each 120 px wide, vertical
    small RED square in the TOP-LEFT corner, small BLUE square in the BOTTOM-RIGHT corner
    white 4px border, white crosshair through the centre

Anything else (fewer/more bands, digits repeating, bands horizontal, squares in the wrong corners)
is the fault, and the digit sequence says exactly how the scan is mapped.

usage: fb_oracle_digits.py          # write the pattern and exit
"""
import mmap, os, sys

FB = '/dev/fb0'
SEGS = {'0': 'abcdef', '1': 'bc', '2': 'abdeg', '3': 'abcdg', '4': 'bcfg',
        '5': 'acdfg', '6': 'acdefg', '7': 'abc', '8': 'abcdefg', '9': 'abcdfg'}
COLOURS = [(255, 0, 0), (255, 128, 0), (255, 255, 0), (0, 200, 0), (0, 255, 255),
           (0, 0, 255), (128, 0, 255), (255, 0, 255), (255, 255, 255), (128, 128, 128)]
LABELS = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0']


def geom():
    vs = open('/sys/class/graphics/fb0/virtual_size').read().strip()
    w, h = (int(x) for x in vs.split(','))
    stride = int(open('/sys/class/graphics/fb0/stride').read().strip())
    bpp = int(open('/sys/class/graphics/fb0/bits_per_pixel').read().strip())
    return w, h, stride, bpp


def main():
    w, h, stride, bpp = geom()
    print('fb0 %dx%d stride=%d bpp=%d' % (w, h, stride, bpp), flush=True)
    if bpp != 32:
        print('!! unexpected bpp, aborting', flush=True)
        return 1
    if os.path.exists('/sys/class/graphics/fb0/blank'):
        try:
            open('/sys/class/graphics/fb0/blank', 'w').write('0')
        except OSError as e:
            print('blank write: %s' % e, flush=True)

    fd = os.open(FB, os.O_RDWR)
    size = stride * h
    m = mmap.mmap(fd, size, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE)
    buf = bytearray(size)
    px = memoryview(buf)

    def rect(x, y, rw, rh, col):
        # row-at-a-time slice assignment: a per-pixel python loop over 2.4M pixels takes ~30 s
        x0 = max(0, x)
        rw = min(rw - (x0 - x), w - x0)
        y0 = max(0, y)
        rh = min(rh - (y0 - y), h - y0)
        if rw <= 0 or rh <= 0:
            return
        row = bytes((col[2] & 0xff, col[1] & 0xff, col[0] & 0xff, 255)) * rw
        for yy in range(y0, y0 + rh):
            o = yy * stride + x0 * 4
            buf[o:o + rw * 4] = row

    def digit(x, y, dw, dh, t, ch):
        segs = SEGS[ch]
        hh = dh // 2
        if 'a' in segs: rect(x + t, y, dw - 2 * t, t, (255, 255, 255))
        if 'b' in segs: rect(x + dw - t, y + t, t, hh - t, (255, 255, 255))
        if 'c' in segs: rect(x + dw - t, y + hh, t, hh - t, (255, 255, 255))
        if 'd' in segs: rect(x + t, y + dh - t, dw - 2 * t, t, (255, 255, 255))
        if 'e' in segs: rect(x, y + hh, t, hh - t, (255, 255, 255))
        if 'f' in segs: rect(x, y + t, t, hh - t, (255, 255, 255))
        if 'g' in segs: rect(x + t, y + hh - t // 2, dw - 2 * t, t, (255, 255, 255))

    bw = w // len(COLOURS)          # 120 px bands
    for i, col in enumerate(COLOURS):
        rect(i * bw, 0, bw, h, col)
        digit(i * bw + (bw - 80) // 2, h // 2 - 60, 80, 120, 14, LABELS[i])

    rect(0, 0, w, 4, (255, 255, 255))               # border
    rect(0, h - 4, w, 4, (255, 255, 255))
    rect(0, 0, 4, h, (255, 255, 255))
    rect(w - 4, 0, 4, h, (255, 255, 255))
    rect(w // 2 - 2, 0, 4, h, (255, 255, 255))      # crosshair
    rect(0, h // 2 - 2, w, 4, (255, 255, 255))
    rect(8, 8, 90, 90, (255, 255, 255))             # TOP-LEFT marker: white box, red core
    rect(20, 20, 66, 66, (255, 0, 0))
    rect(w - 98, h - 98, 90, 90, (255, 255, 255))   # BOTTOM-RIGHT marker: white box, blue core
    rect(w - 86, h - 86, 66, 66, (0, 0, 255))

    m[:] = bytes(buf)
    m.flush()
    m.close()
    os.close(fd)
    print('pattern written: 10 bands of %dpx, digits 1..9,0; RED box top-left; BLUE box bottom-right'
          % bw, flush=True)
    return 0


sys.exit(main())
