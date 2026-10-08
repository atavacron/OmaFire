#!/usr/bin/env python3
"""Paint a row-pitch COMPARISON panel into the live framebuffer.

The faint lines are row-tied and immune to every DSI-layer change we have made (burst /
non-burst, continuous clock, porches, PHY drive, pixel format, our post-init DCS tail), and
they are invisible on black content -- so the remaining candidates are inside the light or
LC-driving path, and the one number that separates those classes is the *pitch in rows*:

    ~2 rows      -> 2-line inversion / dot-inversion visibility (panel polarity)
    4-16 rows    -> a beat between an internal clock (LC row clock or LED boost) and the
                    line rate  (line rate = 168.432 MHz / 1276 = 132.0 kHz)
    ~66 rows     -> the 2 kHz panel PWM (500 us period = 66.0 lines)
    ~100+ rows   -> frame/line-count territory (already eliminated)

Asking "how far apart are they" got no reliable answer, so this pattern makes it a MATCHING
task instead of a measuring one: 8 horizontal bands, each with a reference grating on the
right of a known pitch (1 dark row per N rows) and plain grey on the left. Whichever band's
right half has the same spacing as the faint lines on the left half names the pitch.

usage: drm_fbpitch.py [fb_id|auto]
"""
import fcntl, glob, mmap, os, struct, sys

GETFB = 0xC01C64AD
MAP_DUMB = 0xC01064B3
SEGS = {'0': 'abcdef', '1': 'bc', '2': 'abdeg', '3': 'abcdg', '4': 'bcfg',
        '5': 'acdfg', '6': 'acdefg', '7': 'abc', '8': 'abcdefg', '9': 'abcdfg'}
PITCHES = [2, 4, 6, 8, 12, 16, 24, 32, 66, 100]


def drm_nodes():
    for d in sorted(glob.glob('/sys/kernel/debug/dri/*')):
        base = os.path.basename(d)
        if not base.isdigit():
            continue
        try:
            with open(os.path.join(d, 'name')) as fh:
                name = fh.read().strip()
        except OSError:
            continue
        if name.startswith('mediatek'):
            return os.path.join(d, 'state'), '/dev/dri/card%s' % base
    raise SystemExit('no mediatek DRM device under /sys/kernel/debug/dri')


def active_fb(state):
    plane = cur = None
    for line in open(state):
        line = line.strip()
        if line.startswith('plane['):
            cur = line
        elif line.startswith('crtc=') and cur:
            if line.split('=', 1)[1] not in ('(null)', ''):
                plane = cur
        elif line.startswith('fb=') and cur == plane:
            return int(line.split('=', 1)[1])
    return None


def main():
    arg = sys.argv[1] if len(sys.argv) > 1 else 'auto'
    state, card = drm_nodes()
    fb_id = active_fb(state) if arg == 'auto' else int(arg)
    if fb_id is None:
        print('no scanned-out fb found')
        return 1

    fd = os.open(card, os.O_RDWR)
    b = bytearray(28)
    struct.pack_into('I', b, 0, fb_id)
    fcntl.ioctl(fd, GETFB, b)
    fid, w, h, pitch, bpp, depth, handle = struct.unpack_from('IIIIIII', b, 0)
    print('fb %d: %dx%d pitch=%d bpp=%d' % (fid, w, h, pitch, bpp))
    if not fid or bpp != 32:
        print('!! refusing: no such fb or bpp != 32')
        return 1
    mb = bytearray(16)
    struct.pack_into('IIQ', mb, 0, handle, 0, 0)
    fcntl.ioctl(fd, MAP_DUMB, mb)
    off = struct.unpack_from('IIQ', mb, 0)[2]
    m = mmap.mmap(fd, pitch * h, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=off)
    buf = bytearray(pitch * h)

    def rect(x, y, rw, rh, col):
        x0, y0 = max(0, x), max(0, y)
        rw = min(rw - (x0 - x), w - x0)
        rh = min(rh - (y0 - y), h - y0)
        if rw <= 0 or rh <= 0:
            return
        row = bytes((col[2] & 0xff, col[1] & 0xff, col[0] & 0xff, 255)) * rw
        for yy in range(y0, y0 + rh):
            o = yy * pitch + x0 * 4
            buf[o:o + rw * 4] = row

    def digit(x, y, dw, dh, t, ch, col):
        s = SEGS[ch]
        hh = dh // 2
        if 'a' in s: rect(x + t, y, dw - 2 * t, t, col)
        if 'b' in s: rect(x + dw - t, y + t, t, hh - t, col)
        if 'c' in s: rect(x + dw - t, y + hh, t, hh - t, col)
        if 'd' in s: rect(x + t, y + dh - t, dw - 2 * t, t, col)
        if 'e' in s: rect(x, y + hh, t, hh - t, col)
        if 'f' in s: rect(x, y + t, t, hh - t, col)
        if 'g' in s: rect(x + t, y + hh - t // 2, dw - 2 * t, t, col)

    def number(x, y, dh, t, s, col):
        dw = dh // 2
        for k, ch in enumerate(str(s)):
            digit(x + k * (dw + 10), y, dw, dh, t, ch, col)

    BG = (0x80, 0x80, 0x80)          # the field the faint lines show on
    DARKROW = (0x50, 0x50, 0x50)     # reference grating line: same family, low contrast
    WHITE, BLACK = (255, 255, 255), (0, 0, 0)
    n = len(PITCHES)
    band = h // n
    split = int(w * 0.62)
    for i, p in enumerate(PITCHES):
        y0 = i * band
        rect(0, y0, w, band, BG)
        for r in range(y0, y0 + band, p):        # reference grating, right side only
            rect(split + 40, r, w - split - 40, 1, DARKROW)
        rect(split, y0 + 6, 2, band - 12, WHITE)  # divider between plain and reference
        number(30, y0 + (band - 90) // 2, 90, 14, p, BLACK)   # pitch label, left side
        number(split + 60, y0 + (band - 70) // 2, 70, 12, p, WHITE)

    rect(0, 0, w, 3, WHITE)
    rect(0, h - 3, w, 3, WHITE)
    rect(0, 0, 3, h, WHITE)
    rect(w - 3, 0, 3, h, WHITE)
    rect(w - 130, 10, 120, 90, WHITE)
    rect(w - 115, 25, 90, 60, (255, 0, 0))          # RED = fb top-left corner side

    m[:] = bytes(buf)
    try:
        m.flush()
    except OSError:
        pass
    got = m[:16]
    print('maplen=%d off=%#x %s' % (len(m), off,
          'LANDED' if got == bytes(buf[:16]) else 'DID NOT LAND'))
    m.close()
    os.close(fd)
    print('painted %d bands of %d rows; labels %s; left of the white divider = plain grey '
          '(faint lines as they are), right = reference grating 1 dark row per N rows'
          % (n, band, PITCHES))
    return 0


sys.exit(main())
