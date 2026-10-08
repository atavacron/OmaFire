#!/usr/bin/env python3
"""qemu-dt-diff.py - run kernel #19's early boot under QEMU with two device trees.

A host-only differential test for "why does our DT die before the first initcall".
Everything the kernel does with the DT up to init_IRQ is CPU and memory work (chosen,
memory, reserved-memory, paging, unflatten, PSCI, CPU enumeration), and QEMU's virt
machine has RAM at the same base as sunstone (0x40000000). So the same Image is booted
with a known-good tree and with ours, both after the p10 overlay, both with LK's runtime
fixups applied by hand (docs/DTB-PORT.md section 1), and both with the same QEMU-only
patches:
  - GIC registers moved to QEMU's (dist 0x08000000, redist 0x080a0000);
  - the MT8188 system timer disabled (QEMU has none);
  - PSCI stays "smc": virt with virtualization=on uses the SMC conduit.
Where the two logs diverge is where our DT differs in a way the kernel cares about.

    qemu-dt-diff.py IMAGE GOOD_MERGED.dtb OURS_MERGED.dtb OUTDIR
"""
import os, struct, subprocess, sys

import libfdt

# LK's mblock reservations (live /proc/device-tree, mainline boots), name -> (base, size, nomap)
MBLOCK = [
    ("mblock-1-dramc-rk0", 0x5EC0F000, 0x1000, True),
    ("mblock-2-log_store", 0x13FFC0000, 0x40000, False),
    ("mblock-3-atf-reserved", 0x5FCC0000, 0x200000, True),
    ("mblock-4-atf-log-reserved", 0x5EBFA000, 0x15000, True),
    ("mblock-5-SSPM-reserved", 0x5FFC0000, 0x100000, True),
    ("mblock-6-optee-reserved", 0x600C0000, 0xE000000, True),
    ("mblock-7-MCUPM-reserved", 0x5FEC0000, 0x100000, True),
    ("mblock-8-SPM-reserved", 0x52FF0000, 0x10000, True),
    ("mblock-9-APU-reserved", 0x52200000, 0xD90000, True),
    ("mblock-10-pstore", 0x5EC10000, 0xE0000, True),
    ("mblock-11-minirdump", 0x5ECF0000, 0x10000, True),
    ("mblock-12-me_cmdq_reserved", 0x5EBEA000, 0x10000, False),
    ("mblock-13-framebuffer", 0x796C0000, 0x1C10000, False),
]

CMDLINE = ("earlycon=pl011,mmio32,0x09000000 console=ttyAMA0 keep_bootcon loglevel=8 ignore_loglevel "
           "clk_ignore_unused pd_ignore_unused regulator_ignore_unused bootopt=64S3,32N2,64N2 "
           "panic=-1 cma=64M rdinit=/init")


def node(f, path):
    return f.path_offset(path, libfdt.QUIET_NOTFOUND)


def find_compat(f, compat):
    out, stack = [], [0]
    while stack:
        n = stack.pop()
        try:
            if compat in f.getprop(n, "compatible").as_stringlist():
                out.append(n)
        except libfdt.FdtException:
            pass
        c = f.first_subnode(n, libfdt.QUIET_NOTFOUND)
        while c >= 0:
            stack.append(c)
            c = f.next_subnode(c, libfdt.QUIET_NOTFOUND)
    return out


def lk_fixups(src, dst):
    f = libfdt.Fdt(open(src, "rb").read())
    f.resize(len(f.as_bytearray()) + 65536)
    mem = node(f, "/memory")
    if mem < 0:
        mem = f.add_subnode(0, "memory")
        f.setprop_str(mem, "device_type", "memory")
    f.setprop(mem, "reg", struct.pack(">QQ", 0x40000000, 0x100000000))
    rm = node(f, "/reserved-memory")
    for name, base, size, nomap in MBLOCK:
        n = f.add_subnode(rm, name)
        f.setprop_str(n, "compatible", "mediatek," + name.split("-", 2)[2])
        f.setprop(n, "reg", struct.pack(">QQ", base, size))
        if nomap:
            f.setprop(n, "no-map", b"")
    if node(f, "/reserved-memory/zone-movable-cma-memory") < 0:
        f.add_subnode(rm, "zone-movable-cma-memory")
    ch = node(f, "/chosen")
    f.setprop_str(ch, "bootargs", CMDLINE)
    # QEMU-only patches, identical for both trees.
    for gic in find_compat(f, "arm,gic-v3"):
        f.setprop(gic, "reg", struct.pack(">QQQQ", 0x08000000, 0x10000, 0x080A0000, 0xF60000))
    for t in find_compat(f, "mediatek,mt6765-timer"):
        f.setprop_str(t, "status", "disabled")
    f.pack()
    open(dst, "wb").write(f.as_bytearray())


def run(image, dtb, log, outdir):
    cmd = ("apt-get update -qq >/dev/null && apt-get install -y -qq qemu-system-arm >/dev/null && "
           "timeout --signal=KILL 90 qemu-system-aarch64 -machine virt,virtualization=on,gic-version=3 "
           "-cpu cortex-a76 -smp 1 -m 4096 -nographic -no-reboot "
           f"-kernel /w/Image -dtb /w/{os.path.basename(dtb)} </dev/null || true")
    r = subprocess.run(["docker", "run", "--rm", "-v", f"{outdir}:/w", "debian:trixie", "bash", "-lc", cmd],
                       capture_output=True, text=True)
    open(log, "w").write(r.stdout + r.stderr)


def main():
    image, good, ours, outdir = sys.argv[1:5]
    outdir = os.path.abspath(outdir)
    os.makedirs(outdir, exist_ok=True)
    if os.path.abspath(os.path.dirname(image)) != outdir:
        subprocess.run(["cp", image, os.path.join(outdir, "Image")], check=True)
    for tag, src in (("good", good), ("ours", ours)):
        dtb = os.path.join(outdir, f"{tag}-lk.dtb")
        lk_fixups(src, dtb)
        run(image, dtb, os.path.join(outdir, f"{tag}.log"), outdir)
        print(f"{tag}: {sum(1 for _ in open(os.path.join(outdir, tag + '.log')))} log lines")


if __name__ == "__main__":
    main()
