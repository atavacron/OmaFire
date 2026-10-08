#!/usr/bin/env python3
"""lk-dt-check.py - replay what sunstone's LK does to the kernel device tree, on the host.

Refuses (exit 1) any vendor_boot/dtbo pair that LK would hang on before the kernel
handoff. The rules come from the disassembly of docs/lab/undo-kit/lk-kaeru.img; see
docs/DTB-PORT.md section 1 for the addresses.

    lk-dt-check.py --vendor-boot VB.img --dtbo DTBO.img [--lk-dtb LK_MAIN.dtb] [--out MERGED.dtb]
    lk-dt-check.py --boot-v2 BOOT.img   --dtbo DTBO.img ...

Steps, in LK's order:
  1. vendor_boot v3: dtb_size at 0x834 must be non-zero; the FDT is at
     0x1000 + align4K(vendor_ramdisk_size), raw (d00dfeed) or the FDT right after the
     entry array of a DT table (d7b7ab1e).
  2. dtbo: the first entry with id == 3, or entry 0 if none matches.
  3. Apply it with AOSP libufdt (tools/ufdt-build/ufdt_apply, built from tools/libufdt) to
     the base (fatal on failure) and to LK's own lk_main_dtb (non-fatal, reported).
  4. Size: base + entry <= 0x80000 and merged <= 0x80000.
  5. Merged-tree checks: root 2+2 cells; /chosen with bootargs; kaslr-seed, if present, is
     8 bytes; /reserved-memory with 2+2 cells; no static child overlapping an LK region; no
     mblock-* children; no /bootprof; /apusys_rv (or /soc/apusys_rv) with a status property.
"""
import argparse, os, struct, subprocess, sys, tempfile

import libfdt

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
UFDT = os.path.join(ROOT, "tools", "ufdt-build", "ufdt_apply")
LK_MAIN_DTB = os.path.join(ROOT, "docs", "lab", "dtb", "vendor_boot-fdt0-off3dd040.dtb")

DT_TABLE_MAGIC = 0xD7B7AB1E
FDT_MAGIC = 0xD00DFEED
LK_DTB_MAX = 0x80000

# Regions LK and the preloader reserve at runtime (live /proc/device-tree, 42 mainline boots).
LK_REGIONS = [
    ("APU", 0x52200000, 0xD90000),
    ("SPM", 0x52FF0000, 0x10000),
    ("me_cmdq", 0x5EBEA000, 0x10000),
    ("atf-log", 0x5EBFA000, 0x15000),
    ("dramc-rk0", 0x5EC0F000, 0x1000),
    ("pstore", 0x5EC10000, 0xE0000),
    ("minirdump", 0x5ECF0000, 0x10000),
    ("apu-coredump", 0x5FA20000, 0x280000),
    ("atf", 0x5FCC0000, 0x200000),
    ("MCUPM", 0x5FEC0000, 0x100000),
    ("SSPM", 0x5FFC0000, 0x100000),
    ("optee", 0x600C0000, 0xE000000),
    ("framebuffer", 0x796C0000, 0x1C10000),
    ("log_store", 0x13FFC0000, 0x40000),
]

errors = []


def fail(msg):
    errors.append(msg)
    print("FAIL  " + msg)


def ok(msg):
    print("ok    " + msg)


def be32(b, off):
    return struct.unpack_from(">I", b, off)[0]


def le32(b, off):
    return struct.unpack_from("<I", b, off)[0]


def base_fdt_from_vendor_boot(vb):
    if vb[:8] != b"VNDRBOOT":
        sys.exit("not a vendor_boot image (no VNDRBOOT magic)")
    ver = le32(vb, 8)
    if ver != 3:
        fail(f"vendor_boot header v{ver}; LK on this unit is only exercised with v3")
    ramdisk_size = le32(vb, 24)
    dtb_size = le32(vb, 0x834)
    if dtb_size == 0:
        fail("dtb_size at 0x834 is 0: LK prints \"can't find dtb\"")
    off = 0x1000 + ((ramdisk_size + 0xFFF) & ~0xFFF)
    magic = be32(vb, off)
    if magic == FDT_MAGIC:
        fdt_off = off
        kind = "raw FDT"
    elif magic == DT_TABLE_MAGIC:
        count = be32(vb, off + 16)
        fdt_off = off + 0x20 + 32 * count
        kind = f"DT table ({count} entr{'y' if count == 1 else 'ies'})"
        if count != 1:
            print(f"note  DT table has {count} entries; LK ignores entry fields and takes the FDT after the array")
        if dtb_size and dtb_size != be32(vb, off + 4):
            fail(f"0x834 dtb_size {dtb_size} != table total_size {be32(vb, off + 4)}")
    else:
        fail(f"magic {magic:#010x} at {off:#x}: LK prints 'main dtb is not packed with valid fdt format!'")
        return None
    if be32(vb, fdt_off) != FDT_MAGIC:
        fail(f"no FDT magic at {fdt_off:#x}")
        return None
    size = be32(vb, fdt_off + 4)
    ok(f"vendor_boot v{ver}: {kind}, FDT at {fdt_off:#x}, {size} B")
    return vb[fdt_off:fdt_off + size]


def base_fdt_from_boot_v2(b):
    """decap v2 (0x560416d2) and DTB locate (0x560418b2): page-aligned kernel, ramdisk,
    second and recovery_dtbo, then the DTB; raw FDT or the FDT after a DT table."""
    if b[:8] != b"ANDROID!" or le32(b, 0x28) != 2:
        fail("not a boot header v2 image")
        return None
    ks, ka, rs, ra, ss, sa, tags, page = struct.unpack_from("<8I", b, 8)
    cmd = b[0x40:0x40 + 512].split(b"\0")[0]
    if b"bootopt=64S3,32N2,64N2" not in cmd:
        fail("cmdline lacks bootopt=64S3,32N2,64N2: LK boots the kernel as 32-bit")
    if len(cmd) > 511:
        fail("cmdline longer than 511 B: LK truncates it")
    if rs == 0:
        fail("ramdisk_size is 0")
    if tags != 0x54000000:
        fail(f"tags_addr {tags:#x}: LK copies the DTB there; expected 0x54000000")
    rdo_size, rdo_off = le32(b, 0x660), struct.unpack_from("<Q", b, 0x664)[0]
    if rdo_off:
        print("note  recovery_dtbo_offset is set: LK would take the kernel dtbo from boot.img, not p10")
    dtb_size = le32(b, 0x670)
    if dtb_size == 0:
        fail("dtb_size is 0: LK prints \"can't find v2 dtb\"")
        return None
    al = lambda n: (n + page - 1) // page * page
    off = page + al(ks) + al(rs) + al(ss) + al(rdo_size)
    magic = be32(b, off)
    if magic == DT_TABLE_MAGIC:
        off = off + 0x20 + 32 * be32(b, off + 16)
    elif magic != FDT_MAGIC:
        fail(f"magic {magic:#010x} at {off:#x}: 'main dtb is not packed with valid fdt format!'")
        return None
    size = be32(b, off + 4)
    ok(f"boot v2: page {page}, kernel {ks} B @{ka:#x}, ramdisk {rs} B @{ra:#x}, FDT at {off:#x}, {size} B")
    return b[off:off + size]


def dtbo_entry(dtbo, want_id=3):
    if be32(dtbo, 0) != DT_TABLE_MAGIC:
        fail("dtbo has no DT table magic: LK tries recovery's dtbo, then hangs")
        return None
    count = be32(dtbo, 16)
    entries_off = be32(dtbo, 12)
    entry_size = be32(dtbo, 8)
    chosen = None
    for i in range(count):
        e = entries_off + i * entry_size
        size, offset, eid = be32(dtbo, e), be32(dtbo, e + 4), be32(dtbo, e + 8)
        if eid == want_id:
            chosen = (i, size, offset, eid)
            break
    if chosen is None:
        if count == 0:
            fail("dtbo has 0 entries: LK reads garbage as entry 0 and hangs")
            return None
        e = entries_off
        chosen = (0, be32(dtbo, e), be32(dtbo, e + 4), be32(dtbo, e + 8))
        print(f"note  no dtbo entry with id {want_id}; LK falls back to entry 0")
    i, size, offset, eid = chosen
    if size > LK_DTB_MAX:
        fail(f"dtbo entry {i} is {size} B > 0x80000")
    ok(f"dtbo entry {i} (id {eid}), {size} B")
    return dtbo[offset:offset + size]


def ufdt_apply(base, overlay):
    with tempfile.TemporaryDirectory() as td:
        b, o, out = (os.path.join(td, n) for n in ("base.dtb", "ovl.dtb", "out.dtb"))
        open(b, "wb").write(base)
        open(o, "wb").write(overlay)
        r = subprocess.run([UFDT, b, o, out], capture_output=True, text=True)
        log = (r.stdout + r.stderr).strip()
        if r.returncode != 0 or not os.path.exists(out) or os.path.getsize(out) == 0:
            return None, log
        return open(out, "rb").read(), log


def prop(fdt, node, name):
    try:
        return fdt.getprop(node, name)
    except libfdt.FdtException:
        return None


def check_merged(merged):
    fdt = libfdt.Fdt(merged)
    if len(merged) > LK_DTB_MAX:
        fail(f"merged DT {len(merged)} B > 0x80000: LK panics")
    root = 0
    ac = prop(fdt, root, "#address-cells")
    sc = prop(fdt, root, "#size-cells")
    if ac is None or sc is None or ac.as_uint32() != 2 or sc.as_uint32() != 2:
        fail("root is not #address-cells=2/#size-cells=2: LK writes /memory reg as 2+2")
    else:
        ok("root 2+2 cells")

    chosen = fdt.path_offset("/chosen", libfdt.QUIET_NOTFOUND)
    if chosen < 0:
        fail("/chosen missing: every LK setprop there is ASSERTed")
    else:
        ba = prop(fdt, chosen, "bootargs")
        if ba is None:
            fail("/chosen/bootargs missing: bootargs_init ASSERTs 'fdt_bootargs'")
        else:
            ext = prop(fdt, chosen, "bootargs_ext")
            ok("/chosen/bootargs present" + (f"; bootargs_ext = {ext.as_str()!r}" if ext is not None else ""))
        ks = prop(fdt, chosen, "kaslr-seed")
        if ks is not None and len(ks) != 8:
            fail(f"/chosen/kaslr-seed is {len(ks)} B; LK ASSERTs unless it is 8")

    if fdt.path_offset("/bootprof", libfdt.QUIET_NOTFOUND) >= 0:
        fail("/bootprof exists: LK's add of it ASSERTs")

    # platform_load_apusys_rv (0x5600e060), run by the load-images thread (0x5602b12c) on the
    # kernel DT (get_fdt() = tags_addr, set in decap at 0x560417c4). It looks up /apusys_rv,
    # then /soc/apusys_rv (libfdt: a unit address may follow), and reads "status". Node or
    # property missing -> "failed to find apusys_rv in dtb" -> ASSERT apusys_rv.c:404
    # (0x5600e15c) -> panic, LK halts until the watchdog. status != "okay" is the benign
    # path ("apusys_rv is not ready yet", returns 0); "okay" loads the APU firmware and
    # needs the vendor node's *_buf_sz properties.
    apu = fdt.path_offset("/apusys_rv", libfdt.QUIET_NOTFOUND)
    if apu < 0:
        apu = fdt.path_offset("/soc/apusys_rv", libfdt.QUIET_NOTFOUND)
    if apu < 0:
        fail("no /apusys_rv or /soc/apusys_rv: platform_load_apusys_rv ASSERTs (apusys_rv.c:404)")
    else:
        st = prop(fdt, apu, "status")
        if st is None:
            fail(f"{fdt.get_name(apu)} has no status: platform_load_apusys_rv ASSERTs (apusys_rv.c:404)")
        elif bytes(st)[:4] == b"okay":
            missing = [n for n in ("up_code_buf_sz", "up_coredump_buf_sz", "regdump_buf_sz",
                                   "mdla_coredump_buf_sz", "mvpu_coredump_buf_sz",
                                   "mvpu_sec_coredump_buf_sz") if prop(fdt, apu, n) is None]
            note = f"; missing {missing}" if missing else ""
            print(f"note  {fdt.get_name(apu)} status okay: LK loads the APU firmware (vendor path){note}")
        else:
            ok(f"{fdt.get_name(apu)} status {bytes(st).rstrip(b'\0').decode()!r}: LK skips APU load "
               "(the VPU loader 0x5600f254 then runs and may add vpu_core* nodes)")

    rm = fdt.path_offset("/reserved-memory", libfdt.QUIET_NOTFOUND)
    if rm < 0:
        fail("/reserved-memory missing: mblock_sanity_check spins")
        return
    ac = prop(fdt, rm, "#address-cells")
    sc = prop(fdt, rm, "#size-cells")
    if ac is None or sc is None or ac.as_uint32() != 2 or sc.as_uint32() != 2:
        fail("/reserved-memory is not 2+2 cells")
    child = fdt.first_subnode(rm, libfdt.QUIET_NOTFOUND)
    n = 0
    while child >= 0:
        name = fdt.get_name(child)
        if name.startswith("mblock-"):
            fail(f"/reserved-memory/{name}: LK adds mblock-* itself and ASSERTs on a duplicate")
        reg = prop(fdt, child, "reg")
        if reg is not None and len(reg) >= 16:
            base, size = struct.unpack_from(">QQ", reg, 0)
            for rname, rb, rs in LK_REGIONS:
                if base < rb + rs and rb < base + size:
                    fail(f"/reserved-memory/{name} {base:#x}+{size:#x} overlaps LK {rname} "
                         f"{rb:#x}+{rs:#x}: mblock_sanity_check spins")
        n += 1
        child = fdt.next_subnode(child, libfdt.QUIET_NOTFOUND)
    ok(f"/reserved-memory 2+2, {n} children checked against {len(LK_REGIONS)} LK regions")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    src = ap.add_mutually_exclusive_group(required=True)
    src.add_argument("--vendor-boot", help="vendor_boot image (as flashed to p22)")
    src.add_argument("--boot-v2", help="boot header v2 image carrying its own DTB (as flashed to p20)")
    src.add_argument("--base-dtb", help="a bare base FDT (skips packing checks)")
    ap.add_argument("--dtbo", required=True, help="dtbo image (as flashed to p10)")
    ap.add_argument("--lk-dtb", default=LK_MAIN_DTB, help="LK's lk_main_dtb (default: stock copy)")
    ap.add_argument("--out", help="write the merged kernel DT here")
    a = ap.parse_args()

    if not os.access(UFDT, os.X_OK):
        sys.exit(f"missing {UFDT}; build it (see docs/DTB-PORT.md)")

    if a.vendor_boot:
        base = base_fdt_from_vendor_boot(open(a.vendor_boot, "rb").read())
    elif a.boot_v2:
        base = base_fdt_from_boot_v2(open(a.boot_v2, "rb").read())
    else:
        base = open(a.base_dtb, "rb").read()
    entry = dtbo_entry(open(a.dtbo, "rb").read())
    if base is None or entry is None:
        print("REFUSED")
        return 1
    if len(base) + len(entry) > LK_DTB_MAX:
        fail(f"base {len(base)} + dtbo entry {len(entry)} > 0x80000")

    lk_merged, log = ufdt_apply(open(a.lk_dtb, "rb").read(), entry)
    if lk_merged is None:
        print(f"warn  dtbo does not apply to lk_main_dtb (non-fatal: LK drivers use the un-overlaid copy)\n      {log}")
    else:
        ok("dtbo applies to lk_main_dtb")

    merged, log = ufdt_apply(base, entry)
    if merged is None:
        fail(f"dtbo does not apply to the base: LK hangs before handoff\n      {log}")
    else:
        ok(f"dtbo applies to the base -> {len(merged)} B")
        check_merged(merged)
        if a.out:
            open(a.out, "wb").write(merged)

    print("REFUSED" if errors else "PASS")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
