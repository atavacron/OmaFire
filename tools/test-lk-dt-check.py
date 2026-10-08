#!/usr/bin/env python3
"""Controls for tools/lk-dt-check.py and tools/mk-vendor-boot.py.

Positive:  stock DTB repacked gives the pristine p22 byte for byte, and the check passes.
Negative:  each LK hang condition, injected into the stock DTB, is refused and no image is
           written.
"""
import hashlib, os, struct, subprocess, sys, tempfile

import libfdt

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STOCK = os.path.join(ROOT, "docs", "lab", "dtb", "vendor_boot-fdt0-off3dd040.dtb")
PACK = os.path.join(ROOT, "tools", "mk-vendor-boot.py")
PRISTINE_SHA = "01b3daa945e75e3d54ad9822f30fe807fee22c3be1bc6a828a7e1ee8ad18953b"

passed = failed = 0


def report(name, good, detail=""):
    global passed, failed
    print(("PASS  " if good else "FAIL  ") + name + (f"  ({detail})" if detail else ""))
    if good:
        passed += 1
    else:
        failed += 1


def mutate(fn):
    f = libfdt.Fdt(open(STOCK, "rb").read())
    f.resize(len(f.as_bytearray()) + 4096)
    fn(f)
    f.pack()
    return bytes(f.as_bytearray())


def pack(dtb, td):
    p = os.path.join(td, "in.dtb")
    out = os.path.join(td, "out.img")
    if os.path.exists(out):
        os.unlink(out)
    open(p, "wb").write(dtb)
    r = subprocess.run([sys.executable, PACK, "--dtb", p, "--out", out], capture_output=True, text=True)
    return r.returncode, os.path.exists(out), out, r.stdout + r.stderr


def node(f, path):
    return f.path_offset(path)


def add_resv(name, base, size):
    def fn(f):
        rm = node(f, "/reserved-memory")
        n = f.add_subnode(rm, name)
        f.setprop(n, "reg", struct.pack(">QQ", base, size))
        f.setprop(n, "no-map", b"")
    return fn


NEGATIVE = [
    ("no /chosen", lambda f: f.del_node(node(f, "/chosen"))),
    ("no /chosen/bootargs", lambda f: f.delprop(node(f, "/chosen"), "bootargs")),
    ("4-byte kaslr-seed", lambda f: f.setprop(node(f, "/chosen"), "kaslr-seed", b"\0" * 4)),
    ("no /reserved-memory", lambda f: f.del_node(node(f, "/reserved-memory"))),
    ("/reserved-memory 1+1 cells", lambda f: f.setprop_u32(node(f, "/reserved-memory"), "#size-cells", 1)),
    ("static optee overlap", add_resv("optee@600c0000", 0x600C0000, 0xE000000)),
    ("static partial overlap of atf", add_resv("x@5fd00000", 0x5FD00000, 0x1000)),
    ("mblock-* name", add_resv("mblock-99-test", 0x90000000, 0x1000)),
    ("/bootprof present", lambda f: f.add_subnode(0, "bootprof")),
    ("no __symbols__ (dtbo cannot resolve)", lambda f: f.del_node(node(f, "/__symbols__"))),
]


def main():
    with tempfile.TemporaryDirectory() as td:
        rc, wrote, out, log = pack(open(STOCK, "rb").read(), td)
        same = wrote and hashlib.sha256(open(out, "rb").read()).hexdigest() == PRISTINE_SHA
        report("stock DTB repacks to the pristine p22", rc == 0 and same, log.strip().splitlines()[-1])

        rc, wrote, _, log = pack(mutate(add_resv("ok@90000000", 0x90000000, 0x1000)), td)
        report("non-overlapping static region is accepted", rc == 0 and wrote)

        for name, fn in NEGATIVE:
            rc, wrote, _, log = pack(mutate(fn), td)
            fails = [l.strip() for l in log.splitlines() if l.startswith("FAIL")]
            report(f"refuses: {name}", rc != 0 and not wrote, fails[0][:110] if fails else "no FAIL line")

    print(f"\n{passed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
