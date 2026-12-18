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
    mk-boot-v2.py --kernel Image.gz --ramdisk initramfs.cpio.gz --dtb BASE.dtb --out OUT.img

With --from, kernel, ramdisk and (by default) cmdline are taken from an existing v3
p20 image. Without --from (from scratch) --kernel (Image.gz) and --ramdisk (gzip
cpio) are required; the cmdline and os_version default to the p20 ones (P20_CMDLINE,
P20_OS_VERSION). The v3 image has no vendor fields of its own, so the load addresses
are the stock vendor_boot's: kernel 0x40080000, ramdisk 0x55000000, tags/DTB
0x54000000, page 4096.
The result is checked with tools/lk-dt-check.py (dtbo apply plus LK's fixup rules)
before it is written — when its inputs are present: the p10 dtbo (--dtbo, a device
artefact, default docs/lab/dtb/work/p10-touch3.img), LK's lk_main_dtb and ufdt_apply
(built from tools/libufdt; docs/DTB-PORT.md). On a fresh clone those are missing and
the check is skipped with a note (the image is still written).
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

# The p20 defaults, for a from-scratch image (no --from): the exact cmdline and
# os_version the boot-v2-AQ image carries. Same addresses/page as above.
P20_OS_VERSION = 0x16000194
P20_CMDLINE = (b"bootopt=64S3,32N2,64N2 console=tty0 console=ttyGS0,115200n8 root=/dev/block/mmcblk0p24 rootdelay=5 init=/init loglevel=8 ignore_loglevel clk_ignore_unused panic=10 printk.devkmsg=on androidboot.hardware=sunstone cma=64M regulator_ignore_unused ramoops.mem_address=0x5ec10000 ramoops.mem_size=0xe0000 ramoops.record_size=0x20000 ramoops.console_size=0x40000 ramoops.pmsg_size=0 ramoops.ftrace_size=0 ramoops.ecc=0")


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


def lk_check_missing(dtbo):
    """The LK DT check's inputs. Some are device artefacts, not in the repo (the p10
    dtbo, LK's lk_main_dtb) and ufdt_apply is built from tools/libufdt (docs/DTB-PORT.md).
    Returns the missing ones as (what, path); empty means the check can run."""
    need = [("dtbo image (--dtbo PATH)", dtbo),
            ("lk-dt-check.py", CHECK),
            ("ufdt_apply (build from tools/libufdt; docs/DTB-PORT.md)", os.path.join(ROOT, "tools", "ufdt-build", "ufdt_apply")),
            ("lk_main_dtb (device artefact; docs/DTB-PORT.md)", os.path.join(ROOT, "docs", "lab", "dtb", "vendor_boot-fdt0-off3dd040.dtb"))]
    return [(what, p) for what, p in need if not p or not os.path.exists(p)]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--from", dest="src", help="v3 p20 image to take kernel/ramdisk/cmdline from (omit with --kernel and --ramdisk: build from scratch)")
    ap.add_argument("--dtb", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--cmdline", help="replace the cmdline (default: the source image's)")
    ap.add_argument("--dtbo", default=P10_NOW, help="dtbo image in p10 (for the LK check)")
    ap.add_argument("--kernel", help="replace the kernel (an Image.gz, as LK decompresses it)")
    ap.add_argument("--ramdisk", help="replace the ramdisk (gzip cpio, tools/build-initramfs.sh)")
    a = ap.parse_args()

    if a.src:
        kernel, ramdisk, os_version, cmd = read_v3(a.src)
    else:
        # From scratch: every byte comes from the given inputs (or the p20 defaults).
        if a.kernel is None or a.ramdisk is None:
            sys.exit("no --from: supply --kernel (Image.gz) and --ramdisk (initramfs cpio.gz)")
        kernel, ramdisk, os_version, cmd = b"", b"", P20_OS_VERSION, P20_CMDLINE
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
    missing = lk_check_missing(a.dtbo)
    if missing:
        print("note: LK DT check skipped (its inputs are device artefacts, not in the repo):")
        for what, path in missing:
            print(f"  missing {what}: {path}")
        print("      to run it, provide them (docs/DTB-PORT.md) and pass --dtbo PATH")
        with open(a.out, "wb") as f:
            f.write(img)
    else:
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
