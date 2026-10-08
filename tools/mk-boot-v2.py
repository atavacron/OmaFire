#!/usr/bin/env python3
"""mk-boot-v2.py - pack a boot header v2 image for p20 that carries its own DTB.

With header v2, sunstone's LK takes everything from boot.img and ignores vendor_boot
(p22): tags_addr, page_size, the cmdline and the DTB. The DTB is found after the kernel and
ramdisk at page-aligned offsets. p22 can therefore stay stock, which keeps TWRP (a v3
recovery that takes its DT from p22) and the Recovery -> fastboot rollback working.
Evidence (lk-kaeru.img): decap 0x560415f4, v3 case 0x5604165e (the only reader of
vendor_boot), v2 case 0x560416d2 -> v1/v0 field copies, DTB locate 0x560418b2. See
docs/DTB-PORT.md.

    mk-boot-v2.py --from P20_V3.img --dtb BASE.dtb --out OUT.img [--cmdline "..."] [--dtbo P10.img]

Kernel, ramdisk and (by default) cmdline are taken from an existing v3 p20 image. The
v3 image has no vendor fields of its own, so the load addresses are the stock
vendor_boot's: kernel 0x40080000, ramdisk 0x55000000, tags/DTB 0x54000000, page 4096.
The result is checked with tools/lk-dt-check.py (dtbo apply plus LK's fixup rules)
before it is written.
"""
import argparse, hashlib, os, struct, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CHECK = os.path.join(ROOT, "tools", "lk-dt-check.py")
P10_NOW = os.path.join(ROOT, "docs", "lab", "dtb", "work", "p10-touch3.img")

PAGE = 4096
KERNEL_ADDR = 0x40080000
RAMDISK_ADDR = 0x55000000
TAGS_ADDR = 0x54000000
V2_HEADER_SIZE = 1660
LK_CMDLINE_MAX = 511          # LK writes a NUL at hdr+0x23f; the extra cmdline is not read


def pad(b):
    return b + bytes((-len(b)) % PAGE)


def read_v3(path):
    b = open(path, "rb").read()
    if b[:8] != b"ANDROID!" or struct.unpack_from("<I", b, 40)[0] != 3:
        sys.exit(f"{path} is not a boot header v3 image")
    ks, rs, osv = struct.unpack_from("<3I", b, 8)
    cmd = b[44:44 + 1536].split(b"\0")[0]
    k_off = PAGE
    r_off = k_off + ((ks + PAGE - 1) // PAGE) * PAGE
    return b[k_off:k_off + ks], b[r_off:r_off + rs], osv, cmd


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--from", dest="src", required=True, help="v3 p20 image to take kernel/ramdisk/cmdline from")
    ap.add_argument("--dtb", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--cmdline", help="replace the cmdline (default: the source image's)")
    ap.add_argument("--dtbo", default=P10_NOW, help="dtbo image in p10 (for the LK check)")
    ap.add_argument("--kernel", help="replace the kernel (an Image.gz, as LK decompresses it)")
    ap.add_argument("--ramdisk", help="replace the ramdisk (gzip cpio, tools/build-initramfs.sh)")
    a = ap.parse_args()

    kernel, ramdisk, os_version, cmd = read_v3(a.src)
    if a.kernel is not None:
        kernel = open(a.kernel, "rb").read()
        if kernel[:2] != b"\x1f\x8b":
            sys.exit("--kernel must be gzip-compressed (Image.gz), like the stock one")
    if a.ramdisk is not None:
        ramdisk = open(a.ramdisk, "rb").read()
        if ramdisk[:2] != b"\x1f\x8b":
            sys.exit("--ramdisk must be a gzip cpio")
    if a.cmdline is not None:
        cmd = a.cmdline.encode()
    if b"bootopt=64S3,32N2,64N2" not in cmd:
        sys.exit("cmdline lacks bootopt=64S3,32N2,64N2 (LK reads it from boot.img under v2)")
    if len(cmd) > LK_CMDLINE_MAX:
        sys.exit(f"cmdline is {len(cmd)} B; LK keeps only {LK_CMDLINE_MAX}")
    dtb = open(a.dtb, "rb").read()
    if struct.unpack_from(">I", dtb, 0)[0] != 0xD00DFEED or struct.unpack_from(">I", dtb, 4)[0] != len(dtb):
        sys.exit("--dtb is not a well-formed FDT")

    sha = hashlib.sha1()
    for blob in (kernel, ramdisk, b"", b"", dtb):      # kernel, ramdisk, second, recovery_dtbo, dtb
        sha.update(blob)
        sha.update(struct.pack("<I", len(blob)))

    hdr = bytearray(PAGE)
    hdr[0:8] = b"ANDROID!"
    struct.pack_into("<10I", hdr, 8,
                     len(kernel), KERNEL_ADDR, len(ramdisk), RAMDISK_ADDR,
                     0, 0,                       # second size/addr
                     TAGS_ADDR, PAGE, 2, os_version)
    hdr[0x40:0x40 + len(cmd)] = cmd
    hdr[0x240:0x240 + 20] = sha.digest()
    struct.pack_into("<IQI", hdr, 0x660, 0, 0, V2_HEADER_SIZE)   # recovery_dtbo size/offset, header_size
    struct.pack_into("<IQ", hdr, 0x670, len(dtb), TAGS_ADDR)     # dtb_size, dtb_addr
    img = bytes(hdr) + pad(kernel) + pad(ramdisk) + pad(dtb)

    # Locate the DTB the way LK does (0x560418b2) and make sure it is ours.
    off = PAGE + len(pad(kernel)) + len(pad(ramdisk))
    assert img[off:off + len(dtb)] == dtb

    out_dir = os.path.dirname(os.path.abspath(a.out))
    with tempfile.NamedTemporaryFile(suffix=".img", delete=False, dir=out_dir) as t:
        t.write(img)
    try:
        r = subprocess.run([sys.executable, CHECK, "--boot-v2", t.name, "--dtbo", a.dtbo])
        if r.returncode != 0:
            sys.exit("lk-dt-check refused the image; nothing written")
        os.replace(t.name, a.out)
    finally:
        if os.path.exists(t.name):
            os.unlink(t.name)
    print(f"wrote {a.out}: {len(img)} B, sha256 {hashlib.sha256(img).hexdigest()}")


if __name__ == "__main__":
    main()
