#!/usr/bin/env python3
"""mk-vendor-boot.py - put a base DTB (and optionally a cmdline) into the pristine p22 image.

    mk-vendor-boot.py --dtb OUR.dtb --out p22-new.img [--cmdline "..."] [--dtbo P10.img]

Only the DT region and, if given, the header cmdline change. The vendor ramdisk and
everything before the DT table are kept byte for byte, and that is asserted. Before
writing, the result goes through tools/lk-dt-check.py together with the dtbo that is in
p10 (default: docs/lab/dtb/work/p10-touch3.img). If the check refuses, no image is written.

Layout of the pristine image (docs/CHECKPOINT-20260911-0250-gpu-touch.md):
  0x000     VNDRBOOT header v3; cmdline[2048] at 28; u32 at 0x834 mirrors the table size
  0x1000    vendor ramdisk
  0x3dd000  Android DT table, 1 entry (header 32 + entry 32)
  0x3dd040  the FDT
"""
import argparse, hashlib, os, struct, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PRISTINE = os.path.join(ROOT, "docs", "lab", "undo-kit", "vendor_boot.img")
PRISTINE_SHA = "01b3daa945e75e3d54ad9822f30fe807fee22c3be1bc6a828a7e1ee8ad18953b"
P10_NOW = os.path.join(ROOT, "docs", "lab", "dtb", "work", "p10-touch3.img")
CHECK = os.path.join(ROOT, "tools", "lk-dt-check.py")

TABLE_OFF = 0x3DD000
FDT_OFF = TABLE_OFF + 0x40
HDR_SIZE_FIELD = 0x834
CMDLINE_OFF, CMDLINE_LEN = 28, 2048
DTB_LIMIT = 0x80000


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--dtb", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--cmdline", help="replace the vendor_boot header cmdline")
    ap.add_argument("--dtbo", default=P10_NOW, help="dtbo image that is in p10 (for the LK check)")
    a = ap.parse_args()

    raw = open(PRISTINE, "rb").read()
    if hashlib.sha256(raw).hexdigest() != PRISTINE_SHA:
        sys.exit(f"{PRISTINE} is not the pristine p22")
    dtb = open(a.dtb, "rb").read()
    if struct.unpack_from(">I", dtb, 0)[0] != 0xD00DFEED or struct.unpack_from(">I", dtb, 4)[0] != len(dtb):
        sys.exit("--dtb is not a well-formed FDT (magic or totalsize)")
    if len(dtb) > DTB_LIMIT:
        sys.exit(f"DTB {len(dtb)} B > 0x80000")

    _, total, hsize, esize, ecount, _, _, _ = struct.unpack_from(">8I", raw, TABLE_OFF)
    old_size = struct.unpack_from(">I", raw, TABLE_OFF + hsize)[0]
    assert (hsize, esize, ecount) == (32, 32, 1) and total == 64 + old_size

    img = bytearray(raw)
    end = max(FDT_OFF + old_size, FDT_OFF + len(dtb))
    if end > len(img):
        sys.exit("DTB does not fit in the partition image")
    img[FDT_OFF:end] = bytes(end - FDT_OFF)
    img[FDT_OFF:FDT_OFF + len(dtb)] = dtb
    struct.pack_into(">I", img, TABLE_OFF + 4, 64 + len(dtb))   # table total_size
    struct.pack_into(">I", img, TABLE_OFF + hsize, len(dtb))    # entry dt_size
    struct.pack_into("<I", img, HDR_SIZE_FIELD, 64 + len(dtb))  # header mirror

    if a.cmdline is not None:
        c = a.cmdline.encode()
        if len(c) >= CMDLINE_LEN:
            sys.exit("cmdline too long")
        img[CMDLINE_OFF:CMDLINE_OFF + CMDLINE_LEN] = c + bytes(CMDLINE_LEN - len(c))

    # Nothing outside the header cmdline, the 0x834 mirror and the DT region may change.
    allowed = [(CMDLINE_OFF, CMDLINE_OFF + CMDLINE_LEN), (HDR_SIZE_FIELD, HDR_SIZE_FIELD + 4),
               (TABLE_OFF, end)]
    for i in range(0, len(raw), 4096):
        if raw[i:i + 4096] != img[i:i + 4096]:
            for j in range(i, min(i + 4096, len(raw))):
                if raw[j] != img[j] and not any(lo <= j < hi for lo, hi in allowed):
                    sys.exit(f"internal error: byte {j:#x} changed outside the allowed regions")

    with tempfile.NamedTemporaryFile(suffix=".img", delete=False,
                                     dir=os.path.dirname(os.path.abspath(a.out))) as t:
        t.write(img)
    try:
        r = subprocess.run([sys.executable, CHECK, "--vendor-boot", t.name, "--dtbo", a.dtbo])
        if r.returncode != 0:
            sys.exit("lk-dt-check refused the image; nothing written")
        os.replace(t.name, a.out)
    finally:
        if os.path.exists(t.name):
            os.unlink(t.name)
    print(f"wrote {a.out} sha256 {hashlib.sha256(img).hexdigest()}")


if __name__ == "__main__":
    main()
