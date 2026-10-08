#!/usr/bin/env python3
"""Paint a flat grey-level ladder into the framebuffer that is currently scanned out.

Why this pattern: the reported defect is faint thin vertical lines over a picture whose
framebuffer is provably clean, so the lines are added between the fb and the glass. A
grey ladder separates the two remaining classes of cause:

  * lines on EVERY band (incl. black and light) at fixed columns -> data/packet-level
    (lane packing, packet end alignment, line byte count)
  * lines only on the mid/dark bands, gone at black and near-white -> panel-level
    (inversion / VCOM / source-driver), i.e. not a DSI transport problem at all

Bands (framebuffer x, portrait 1200x2000):
    0x00 black | 0x40 dark | 0x80 mid | 0xC0 light   (four 300px vertical bands)
plus a 3px white border, a RED block in the fb's TOP-LEFT and a BLUE block in the
fb's BOTTOM-RIGHT so the glass can be related back to fb coordinates unambiguously
(same convention as drm_fbarrow.py / drm_fbpaint.py).

usage: drm_fbgray.py [fb_id|auto]     (no modeset; DRM_IOCTL_MODE_GETFB + MAP_DUMB + mmap)
"""
import fcntl, glob, mmap, os, struct, sys

GETFB = 0xC01C64AD
MAP_DUMB = 0xC01064B3


def drm_nodes():
    """(debugfs state file, /dev/dri/cardN) for the mediatek DRM device -- index is not stable."""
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


def active_fb():
    """fb id wired to a CRTC right now (so we always paint the live buffer)."""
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
    fb_id = active_fb() if arg == 'auto' else int(arg)
    if fb_id is None:
        print('no scanned-out fb found')
        return 1

    fd = os.open(drm_nodes()[1], os.O_RDWR)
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

    GREYS = [(0, 0, 0), (0x40, 0x40, 0x40), (0x80, 0x80, 0x80), (0xC0, 0xC0, 0xC0)]
    bw = w // len(GREYS)
    for i, col in enumerate(GREYS):
        rect(i * bw, 0, bw, h, col)
    WHITE = (255, 255, 255)
    rect(0, 0, w, 3, WHITE)
    rect(0, h - 3, w, 3, WHITE)
    rect(0, 0, 3, h, WHITE)
    rect(w - 3, 0, 3, h, WHITE)
    rect(10, 10, 120, 120, WHITE)
    rect(25, 25, 90, 90, (255, 0, 0))
    rect(w - 130, h - 130, 120, 120, WHITE)
    rect(w - 115, h - 115, 90, 90, (0, 0, 255))

    m[:] = bytes(buf)
    try:
        m.flush()
    except OSError:
        pass
    got = m[:16]
    print('maplen=%d off=%#x %s' % (len(m), off,
          'LANDED' if got == bytes(buf[:16]) else 'DID NOT LAND (%s)' % got.hex()))
    m.close()
    os.close(fd)
    print('painted 4 grey bands of %dpx: black | 0x40 | 0x80 | 0xC0 (fb x 0..%d); '
          'RED fb-top-left, BLUE fb-bottom-right' % (bw, w))
    return 0


sys.exit(main())
