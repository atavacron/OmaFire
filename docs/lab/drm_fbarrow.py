#!/usr/bin/env python3
"""Paint an orientation-unambiguous oracle into a DRM framebuffer (no modeset; buffer is live).

Contents (framebuffer coordinates):
    ten 120px vertical colour bands, digits 1..9,0
    a black card in the centre holding a large WHITE ARROW pointing UP and the letter F
    RED block top-left, BLUE block bottom-right

The arrow removes all ambiguity: whichever way it points on the glass IS the scanout rotation
(up = 0 deg, right = 90 deg CW, down = 180, left = 270). The F additionally rules out mirroring.

usage: drm_fbarrow.py <fb_id>
"""
import fcntl, glob, mmap, os, struct, sys

GETFB = 0xC01C64AD
MAP_DUMB = 0xC01064B3


def drm_nodes():
    """(debugfs state file, /dev/dri/cardN) for the mediatek DRM device.

    The card index is NOT stable: reloading the panel module re-registers the DRM device and it comes
    back as card1, card2, ... (measured 2026-09-20), so resolve by driver name, never by index.
    """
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
SEGS = {'0': 'abcdef', '1': 'bc', '2': 'abdeg', '3': 'abcdg', '4': 'bcfg',
        '5': 'acdfg', '6': 'acdefg', '7': 'abc', '8': 'abcdefg', '9': 'abcdfg'}
COLOURS = [(255, 0, 0), (255, 128, 0), (255, 255, 0), (0, 200, 0), (0, 255, 255),
           (0, 0, 255), (128, 0, 255), (255, 0, 255), (255, 255, 255), (128, 128, 128)]
LABELS = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0']
WHITE = (255, 255, 255)
BLACK = (0, 0, 0)


def active_fb():
    """fb id of the plane that is wired to a CRTC right now (so the oracle always paints live)."""
    plane = None
    cur = None
    for line in open(drm_nodes()[0]):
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
    if arg == 'auto':
        fb_id = active_fb()
        print('auto-detected active fb: %s' % fb_id)
        if not fb_id:
            print('!! no plane is attached to a CRTC - set a mode first (modetest -s ...)')
            return 1
    else:
        fb_id = int(arg, 0)
    state, card = drm_nodes()
    fd = os.open(card, os.O_RDWR)
    b = bytearray(28)
    struct.pack_into('I', b, 0, fb_id)
    fcntl.ioctl(fd, GETFB, b)
    fid, w, h, pitch, bpp, depth, handle = struct.unpack_from('IIIIIII', b, 0)
    if not fid or bpp != 32:
        print('!! bad fb %d (id=%d bpp=%d)' % (fb_id, fid, bpp))
        return 1
    print('painting fb %d: %dx%d pitch=%d handle=%d' % (fid, w, h, pitch, handle))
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

    def digit(x, y, dw, dh, t, ch):
        s = SEGS[ch]
        hh = dh // 2
        if 'a' in s: rect(x + t, y, dw - 2 * t, t, WHITE)
        if 'b' in s: rect(x + dw - t, y + t, t, hh - t, WHITE)
        if 'c' in s: rect(x + dw - t, y + hh, t, hh - t, WHITE)
        if 'd' in s: rect(x + t, y + dh - t, dw - 2 * t, t, WHITE)
        if 'e' in s: rect(x, y + hh, t, hh - t, WHITE)
        if 'f' in s: rect(x, y + t, t, hh - t, WHITE)
        if 'g' in s: rect(x + t, y + hh - t // 2, dw - 2 * t, t, WHITE)

    # bands
    bw = w // len(COLOURS)
    for i, col in enumerate(COLOURS):
        rect(i * bw, 0, bw, h, col)
        digit(i * bw + (bw - 80) // 2, 60, 80, 120, 14, LABELS[i])
    # corner markers
    rect(8, 8, 90, 90, WHITE)
    rect(20, 20, 66, 66, (255, 0, 0))
    rect(w - 98, h - 98, 90, 90, WHITE)
    rect(w - 86, h - 86, 66, 66, (0, 0, 255))

    # centre card with arrow (pointing UP = towards y=0) + letter F
    cx, cy = w // 2, h // 2
    rect(cx - 260, cy - 380, 520, 760, BLACK)
    rect(cx - 258, cy - 378, 516, 756, WHITE)
    rect(cx - 250, cy - 370, 500, 740, BLACK)
    ax, ay = cx + 60, cy - 250          # arrow apex x, apex y
    half_base, shaft_w, shaft_h = 130, 44, 260
    base_y = ay + 300
    for y in range(ay, base_y):
        hh2 = int((y - ay) / (base_y - ay) * half_base)
        rect(ax - hh2, y, 2 * hh2 if hh2 else 1, 1, WHITE)
    rect(ax - shaft_w // 2, base_y, shaft_w, shaft_h, WHITE)
    # letter F
    fx, fy = cx - 230, cy - 250
    rect(fx, fy, 44, 320, WHITE)
    rect(fx, fy, 150, 44, WHITE)
    rect(fx, fy + 130, 120, 44, WHITE)

    m[:] = bytes(buf)
    try:
        m.flush()
    except OSError:
        pass
    m.close()
    os.close(fd)
    print('done: arrow points UP (framebuffer y=0) with F beside it; bands 1..9,0 across the top')
    return 0


sys.exit(main())
