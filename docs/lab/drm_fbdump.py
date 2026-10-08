#!/usr/bin/env python3
"""Read back a DRM framebuffer's pixels (read-only: GETFB + MAP_DUMB + mmap, no modeset).

Lets us know exactly what the compositor/modetest put in the scanned-out fb, so a report of what the
glass shows becomes a measurable mapping instead of a guess.

usage: drm_fbdump.py <fb_id> [step]
       drm_fbdump.py 62 25        # sample every 25th pixel, print per-column and per-row colours
"""
import ctypes, fcntl, glob, mmap, os, struct, sys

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


def dump(card, fb_id, step):
    fd = os.open(card, os.O_RDWR)
    buf = bytearray(28)
    struct.pack_into('I', buf, 0, fb_id)
    fcntl.ioctl(fd, GETFB, buf)
    fid, w, h, pitch, bpp, depth, handle = struct.unpack_from('IIIIIII', buf, 0)
    print('fb %d: %dx%d pitch=%d bpp=%d depth=%d handle=%d' % (fid, w, h, pitch, bpp, depth, handle))
    if not fid:
        return 1
    mb = bytearray(16)
    struct.pack_into('IIQ', mb, 0, handle, 0, 0)
    fcntl.ioctl(fd, MAP_DUMB, mb)
    off = struct.unpack_from('IIQ', mb, 0)[2]
    size = pitch * h
    m = mmap.mmap(fd, size, mmap.MAP_SHARED, mmap.PROT_READ, offset=off)
    data = m[:]
    nbytes = bpp // 8

    def px(x, y):
        o = y * pitch + x * nbytes
        return data[o], data[o + 1], data[o + 2]

    print('-- per-column (x, step %d, y=h/2) --' % step)
    for x in range(0, w, step):
        r, g, b = px(x, h // 2)
        print('  x=%4d  %02x%02x%02x' % (x, r, g, b))
    print('-- per-row (y, step %d, x=w/2) --' % step)
    for y in range(0, h, step):
        r, g, b = px(w // 2, y)
        print('  y=%4d  %02x%02x%02x' % (y, r, g, b))
    # global: distinct colours on the centre row / centre column (boundaries matter more than values)
    def runs(pixels):
        out = []
        cur = None
        for i, c in enumerate(pixels):
            if cur is None or c != cur[1]:
                if cur is not None:
                    out.append((cur[0], i - 1, cur[1]))
                cur = (i, c)
        if cur is not None:
            out.append((cur[0], len(pixels) - 1, cur[1]))
        return out

    row = [px(x, h // 2) for x in range(w)]
    col = [px(w // 2, y) for y in range(h)]
    print('centre-row colour runs: %d, lengths=%s' % (len(runs(row)), [e - s + 1 for s, e, _ in runs(row)][:20]))
    print('centre-col colour runs: %d, lengths=%s' % (len(runs(col)), [e - s + 1 for s, e, _ in runs(col)][:20]))
    m.close()
    os.close(fd)
    return 0


if __name__ == '__main__':
    fb = int(sys.argv[1]) if len(sys.argv) > 1 else 62
    st = int(sys.argv[2]) if len(sys.argv) > 2 else 25
    sys.exit(dump(drm_card(), fb, st))
