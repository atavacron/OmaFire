#!/usr/bin/env python3
"""Paint a full-screen oracle directly into the framebuffer that is currently scanned out.

Read-only-ish path with NO modeset: DRM_IOCTL_MODE_GETFB -> DRM_IOCTL_MODE_MAP_DUMB -> mmap(PROT_WRITE).
The display controller re-reads this buffer every frame, so the glass updates without an atomic
commit. Intended use: let a client (modetest) set the mode and leak its fb, then paint into that fb.

Pattern (1200x2000 portrait):
    ten 120px bands left -> right, colours red orange yellow green cyan blue purple magenta white grey,
    each stamped with its index digit (7-segment): 1 2 3 4 5 6 7 8 9 0
    white 4px border + centre crosshair
    RED block in the TOP-LEFT corner, BLUE block in the BOTTOM-RIGHT corner

usage: drm_fbpaint.py [fb_id]
"""
import fcntl, glob, mmap, os, struct, sys

GETFB = 0xC01C64AD
MAP_DUMB = 0xC01064B3


def drm_card():
    """mediatek's /dev/dri/cardN -- the index shifts when the panel module reloads, so resolve by name."""
    for d in sorted(glob.glob('/sys/kernel/debug/dri/*')):
        base = os.path.basename(d)
        if not base.isdigit():
            continue
        try:
            if open(os.path.join(d, 'name')).read().startswith('mediatek'):
                return '/dev/dri/card%s' % base
        except OSError:
            continue
    raise SystemExit('no mediatek DRM card under /sys/kernel/debug/dri')
SEGS = {'0': 'abcdef', '1': 'bc', '2': 'abdeg', '3': 'abcdg', '4': 'bcfg',
        '5': 'acdfg', '6': 'acdefg', '7': 'abc', '8': 'abcdefg', '9': 'abcdfg'}
COLOURS = [(255, 0, 0), (255, 128, 0), (255, 255, 0), (0, 200, 0), (0, 255, 255),
           (0, 0, 255), (128, 0, 255), (255, 0, 255), (255, 255, 255), (128, 128, 128)]
LABELS = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0']


def main():
    fb_id = int(sys.argv[1]) if len(sys.argv) > 1 else 62
    fd = os.open(drm_card(), os.O_RDWR)
    b = bytearray(28)
    struct.pack_into('I', b, 0, fb_id)
    fcntl.ioctl(fd, GETFB, b)
    fid, w, h, pitch, bpp, depth, handle = struct.unpack_from('IIIIIII', b, 0)
    print('fb %d: %dx%d pitch=%d bpp=%d handle=%d' % (fid, w, h, pitch, bpp, handle))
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

    def digit(x, y, dw, dh, t, ch):
        s = SEGS[ch]
        hh = dh // 2
        if 'a' in s: rect(x + t, y, dw - 2 * t, t, (255, 255, 255))
        if 'b' in s: rect(x + dw - t, y + t, t, hh - t, (255, 255, 255))
        if 'c' in s: rect(x + dw - t, y + hh, t, hh - t, (255, 255, 255))
        if 'd' in s: rect(x + t, y + dh - t, dw - 2 * t, t, (255, 255, 255))
        if 'e' in s: rect(x, y + hh, t, hh - t, (255, 255, 255))
        if 'f' in s: rect(x, y + t, t, hh - t, (255, 255, 255))
        if 'g' in s: rect(x + t, y + hh - t // 2, dw - 2 * t, t, (255, 255, 255))

    bw = w // len(COLOURS)
    for i, col in enumerate(COLOURS):
        rect(i * bw, 0, bw, h, col)
        digit(i * bw + (bw - 80) // 2, h // 2 - 60, 80, 120, 14, LABELS[i])
    rect(0, 0, w, 4, (255, 255, 255))
    rect(0, h - 4, w, 4, (255, 255, 255))
    rect(0, 0, 4, h, (255, 255, 255))
    rect(w - 4, 0, 4, h, (255, 255, 255))
    rect(w // 2 - 2, 0, 4, h, (255, 255, 255))
    rect(0, h // 2 - 2, w, 4, (255, 255, 255))
    rect(8, 8, 90, 90, (255, 255, 255))
    rect(20, 20, 66, 66, (255, 0, 0))
    rect(w - 98, h - 98, 90, 90, (255, 255, 255))
    rect(w - 86, h - 86, 66, 66, (0, 0, 255))

    m[:] = bytes(buf)
    try:
        m.flush()          # EINVAL on device mappings is expected and harmless (memory is coherent)
    except OSError:
        pass
    got = m[:16]
    print('maplen=%d off=%#x wrote=%s readback=%s  %s'
          % (len(m), off, buf[:16].hex(), got.hex(), 'LANDED' if got == bytes(buf[:16]) else 'DID NOT LAND'))
    m.close()
    os.close(fd)
    print('painted %d bands of %dpx: digits 1..9,0 left->right; RED top-left; BLUE bottom-right'
          % (len(COLOURS), bw))
    return 0


sys.exit(main())
