#!/usr/bin/env python3
"""Paint a numbered 12-band ruler into the framebuffer that is currently scanned out.

Why: the faint thin lines are present on every grey level, so they are in the data path,
not an LCD/VCOM artefact -- what is still unknown is WHERE IN THE LINE they fall. mmtk's
per-line timing has three distinct regions that can each produce a fixed column defect:

    start of line (HS entry)  -> PHY entry timing (l_prep / hs_zero / hs_trail)
    end of line (packet end)  -> HFP idle, EOT handling (TXRX DIS_EOT)
    everywhere, periodic     -> byte packing / bpp-dependent structure

A labelled ruler converts the report into a coordinate: the bands are numbered, so the
answer is orientation-independent ("the lines are in band 7", not "on the left").

Layout (framebuffer 1200x2000, portrait -- no compositor transform is active, so the fb maps
1:1 to the panel's own scan):
    12 vertical bands of 100 px, alternating grey 0x00 / 0xC0, each stamped with its index
    (1..9, A, B, C) in a 7-segment font, digits drawn mid-height so they do not hide a line
    3px white border, RED block at fb top-left, BLUE block at fb bottom-right

usage: drm_fbruler.py [fb_id|auto]
"""
import fcntl, glob, mmap, os, struct, sys

GETFB = 0xC01C64AD
MAP_DUMB = 0xC01064B3
SEGS = {'0': 'abcdef', '1': 'bc', '2': 'abdeg', '3': 'abcdg', '4': 'bcfg',
        '5': 'acdfg', '6': 'acdefg', '7': 'abc', '8': 'abcdefg', '9': 'abcdfg',
        'A': 'abcefg', 'B': 'cdefg', 'C': 'adef'}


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
    LABELS = ['1', '2', '3', '4', '5', '6', '7', '8', '9', 'A', 'B', 'C']
    bw = w // len(LABELS)
    dy, dh = 940, 120
    for i, lab in enumerate(LABELS):
        bg = GREY_DARK if i % 2 == 0 else GREY_LIGHT
        fg = GREY_LIGHT if i % 2 == 0 else GREY_DARK
        rect(i * bw, 0, bw, h, bg)
        digit(i * bw + (bw - 60) // 2, dy, 60, dh, 12, lab, fg)

    rect(0, 0, w, 3, WHITE)
    rect(0, h - 3, w, 3, WHITE)
    rect(0, 0, 3, h, WHITE)
    rect(w - 3, 0, 3, h, WHITE)
    rect(10, 10, 120, 120, WHITE)
    rect(25, 25, 90, 90, RED)
    rect(w - 130, h - 130, 120, 120, WHITE)
    rect(w - 115, h - 115, 90, 90, BLUE)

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
    print('painted 12 bands of %dpx labelled 1..9,A,B,C along fb x (bands %s); '
          'RED = fb top-left corner, BLUE = fb bottom-right'
          % (bw, ' '.join('%s=%d-%d' % (l, i * bw, (i + 1) * bw - 1)
                          for i, l in enumerate(LABELS))))
    return 0


sys.exit(main())
