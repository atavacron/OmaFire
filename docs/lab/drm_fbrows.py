#!/usr/bin/env python3
"""Paint a numbered ROW ruler (20 horizontal stripes of 100 rows) into the live framebuffer.

Why: the defect was measured to be horizontal on the glass while no compositor transform is
active, so the fb maps 1:1 to the panel's own scan -- the lines are therefore tied to ROW
index (line number within the frame), not to a pixel position inside a line. Row index is
exactly where a vertical/frame-timing defect lives: a line-count mismatch between the host's
vtotal and the panel's own scan, an LP->HS wakeup at the frame start, or the panel's
per-frame low-power window. The position along the frame tells those apart:

    stripes 1-2   -> the seam is at the frame start (just after vsync)
    stripes T-U   -> the seam is at the frame end (the panel finishes late/early)
    all stripes   -> periodic per-N-lines -> line time itself, not the frame

Layout (framebuffer 1200x2000): 20 stripes of 100 rows, alternating grey 0x00 / 0xC0, each
stamped with its index (1..9, A..K) near the left edge in a 7-segment font; 3px white border,
RED block at fb top-left, BLUE block at fb bottom-right.

usage: drm_fbrows.py [fb_id|auto]
"""
import fcntl, glob, mmap, os, struct, sys

GETFB = 0xC01C64AD
MAP_DUMB = 0xC01064B3
SEGS = {'0': 'abcdef', '1': 'bc', '2': 'abdeg', '3': 'abcdg', '4': 'bcfg',
        '5': 'acdfg', '6': 'acdefg', '7': 'abc', '8': 'abcdefg', '9': 'abcdfg',
        'A': 'abcefg', 'B': 'cdefg', 'C': 'adef', 'D': 'bcdeg', 'E': 'adefg',
        'F': 'aefg', 'G': 'acdef', 'H': 'bcefg', 'I': 'bc', 'J': 'bcd', 'K': 'bcefg'}
LABELS = ['1', '2', '3', '4', '5', '6', '7', '8', '9', 'A', 'B', 'C', 'D', 'E',
          'F', 'G', 'H', 'I', 'J', 'K']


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

    GREY_DARK, GREY_LIGHT = (0, 0, 0), (0xC0, 0xC0, 0xC0)
    WHITE, RED, BLUE = (255, 255, 255), (255, 0, 0), (0, 0, 255)
    sh = h // len(LABELS)          # 100 rows per stripe
    dw, dh, t = 70, 70, 12
    for i, lab in enumerate(LABELS):
        dark = i % 2 == 0
        rect(0, i * sh, w, sh, GREY_DARK if dark else GREY_LIGHT)
        fg = GREY_LIGHT if dark else GREY_DARK
        digit(40, i * sh + (sh - dh) // 2, dw, dh, t, lab, fg)

    rect(0, 0, w, 3, WHITE)
    rect(0, h - 3, w, 3, WHITE)
    rect(0, 0, 3, h, WHITE)
    rect(w - 3, 0, 3, h, WHITE)
    rect(200, 10, 120, 100, WHITE)
    rect(215, 25, 90, 70, RED)
    rect(w - 320, h - 110, 120, 100, WHITE)
    rect(w - 305, h - 95, 90, 70, BLUE)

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
    print('painted %d stripes of %d rows labelled %s; label %s = fb rows %d-%d; '
          'RED = fb top-left, BLUE = fb bottom-right'
          % (len(LABELS), sh, ' '.join(LABELS), LABELS[0], 0, sh - 1))
    return 0


sys.exit(main())
