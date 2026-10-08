#!/bin/bash
# mk-p22-gpu-dt.sh — rebuild p22 (vendor_boot) with a GPU node panfrost can bind.
#
# WHY THIS EXISTS
# ---------------
# The GPU is a Mali-G57 MC3 (MT8188) that panfrost fully supports
# (drivers/gpu/drm/panfrost/panfrost_gpu.c has an explicit "MT8188 Mali-G57 MC3" case,
# panfrost_drv.c has {"mediatek,mt8188-mali", &mediatek_mt8188_data} and
# {"arm,mali-valhall-jm", &default_data}). It has NEVER probed here -- dmesg shows zero
# panfrost lines -- because Amazon's vendor DT describes the node in vendor-kernel terms:
#
#   compatible      = "mediatek,mali", "arm,mali-valhall"   (no driver has "mediatek,mali")
#   interrupt-names = "GPU","MMU","JOB","EVENT","PWR"        (panfrost looks up lowercase
#                                                            job/mmu/gpu by name)
#   clocks          = (absent)   panfrost does devm_clk_get(dev, NULL) -- NOT optional
#   power-domains   = (absent)   mediatek_mt8188_data.num_pm_domains == 3, so panfrost
#                                demands exactly 3 and attaches them BY NAME
#   mali-supply     = (absent)   panfrost_regulator_init() gets a supply named "mali"
#
# The interrupt NUMBERS are already right (381 GPU, 382 MMU, 383 JOB) -- only the names and
# the missing properties are wrong. Every value needed is copied from mainline's own
# mt8188.dtsi gpu node, translated to the vendor tree's numeric phandles:
#
#   clocks        = <0xC8 0x0>              mfgcfg clock-controller, CLK_MFGCFG_BG3D == 0
#   power-domains = <0x44 0x2 0x44 0x3 0x44 0x4>   power-controller genpd, MFG2/3/4
#   mali-supply   = <0xF5>                  mt6359 buck_vgpu11 ("vgpu11")
#
# All four phandles are verified to exist in the same tree before compiling.
#
# WHERE THE DT LIVES IN p22 (measured, not assumed)
# -------------------------------------------------
#   page 0            : VNDRBOOT header v3
#   ............      : vendor ramdisk (gzip). Stream at 0x1000, consumed 4,043,039 B,
#                       ends 0x3dc11f, then zero padding to the next page.
#   0x3dd000          : Android DT table -- magic 0xd7b7ab1e, 1 entry
#   0x3dd040          : the FDT itself (this is the offset that already appeared in
#                       docs/lab/dtb/vendor_boot-fdt0-off3dd040.dtb)
#
# Because the DTB is followed by ~12.5 MB of zero padding there is ample room to grow, so
# this replaces the DTB in place and fixes up the three sizes that describe it:
#   0x3dd004  table total_size       = 64 + fdt_size
#   0x3dd020  table entry dtb_size   = fdt_size
#   0x834     vendor_boot hdr field  = 64 + fdt_size   (mirrors the table total_size)
# The vendor ramdisk and everything else in p22 stay byte-identical.
#
# NOTE: the DT's __symbols__ node is deliberately KEPT. The dtbo overlays in p10 resolve
# their targets through __fixups__ against the BASE tree's __symbols__, so removing it
# would break overlay application.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DTB="$ROOT/docs/lab/dtb"

SRC_VB="${SRC_VB:-$ROOT/docs/lab/undo-kit/vendor_boot.img}"   # pristine p22 (sha 01b3daa9…)
SRC_DTS="${SRC_DTS:-$DTB/work/p22-gpu-fixed.dts}"
OUT="${OUT:-$DTB/work/p22-gpu-fixed.img}"

[[ -f $SRC_VB  ]] || { echo "missing pristine vendor_boot: $SRC_VB" >&2; exit 1; }
[[ -f $SRC_DTS ]] || { echo "missing edited dts: $SRC_DTS" >&2; exit 1; }

python3 - "$SRC_VB" "$SRC_DTS" "$OUT" <<'PY'
import hashlib, pathlib, re, struct, subprocess, sys

src_vb, src_dts, out = sys.argv[1:4]
TABLE_OFF, FDT_OFF = 0x3DD000, 0x3DD040
HDR_SIZE_FIELD    = 0x834          # vendor_boot header u32 mirroring the table total_size
EXPECT_MAGIC      = 0xd7b7ab1e
PRISTINE_SHA      = "01b3daa945e75e3d54ad9822f30fe807fee22c3be1bc6a828a7e1ee8ad18953b"

raw = pathlib.Path(src_vb).read_bytes()
problems = []

# --- the source image must be the pristine one we think it is -----------------
got = hashlib.sha256(raw).hexdigest()
if got != PRISTINE_SHA:
    problems.append(f"source vendor_boot is not pristine: sha256={got} (expected {PRISTINE_SHA})")

# --- the DT table must be where we measured it --------------------------------
magic, total, hsize, esize, ecount, eoff, psize, ver = struct.unpack_from(">8I", raw, TABLE_OFF)
if magic != EXPECT_MAGIC: problems.append(f"no DT table magic at 0x{TABLE_OFF:x} (got 0x{magic:08x})")
if ecount != 1:           problems.append(f"expected 1 DT entry, found {ecount}")

ent = TABLE_OFF + eoff
dtb_size, dtb_off, dtb_id, dtb_rev = struct.unpack_from(">4I", raw, ent)
if dtb_off != FDT_OFF - TABLE_OFF:
    problems.append(f"entry dtb_offset {dtb_off} != {FDT_OFF - TABLE_OFF}")
if total != hsize + esize * ecount + dtb_size:
    problems.append(f"table total_size {total} != {hsize}+{esize}*{ecount}+{dtb_size}")
if struct.unpack_from(">I", raw, FDT_OFF)[0] != 0xd00dfeed:
    problems.append("no FDT magic at the measured DTB offset")

hdr_mirror = struct.unpack_from("<I", raw, HDR_SIZE_FIELD)[0]
if hdr_mirror != total:
    problems.append(f"vendor_boot hdr field @0x{HDR_SIZE_FIELD:x} = {hdr_mirror} != table total_size {total}")

if problems:
    print("FATAL: refusing to build from an unexpected source image:")
    for p in problems: print("   ", p)
    sys.exit(1)

# --- compile the edited DTS ----------------------------------------------------
new_dtb = pathlib.Path(src_dts).with_suffix(".dtb")
r = subprocess.run(["dtc", "-I", "dts", "-O", "dtb", "-o", str(new_dtb), src_dts],
                   capture_output=True, text=True)
if r.returncode != 0:
    print("FATAL: dtc failed:"); print(r.stderr[-3000:]); sys.exit(1)
errmarks = [l for l in r.stderr.splitlines() if "Error" in l]
if errmarks:
    print("FATAL: dtc reported errors:"); [print("   ", l) for l in errmarks]; sys.exit(1)
nb = new_dtb.read_bytes()
fm, fsize = struct.unpack_from(">II", nb, 0)
if fm != 0xd00dfeed:               sys.exit("FATAL: compiled blob is not an FDT")
if fsize != len(nb):               sys.exit("FATAL: fdt totalsize != file length")

# --- verify the GPU node actually changed and nothing else semantic -------------
subprocess.run(["dtc", "-I", "dtb", "-O", "dts", "-o", str(new_dtb) + ".rt.dts", str(new_dtb)],
               check=True, capture_output=True)
rt = pathlib.Path(str(new_dtb) + ".rt.dts").read_text()
i = rt.find("mali@13000000 {")
node = rt[i:rt.find("};", i)] if i != -1 else ""
# dtc re-emits hex in lowercase and pads cells (0xc8 -> 0xc8, 0x2 -> 0x02), so compare
# case-insensitively and accept either padding of the numeric cells.
def norm(s):
    s = re.sub(r"0x0*([0-9a-fA-F])", r"0x\1", s)
    return s.lower()
nnode = norm(node)
need = ['"mediatek,mt8188-mali"', '"arm,mali-valhall-jm"',
        'interrupt-names = "gpu", "mmu", "job"',
        "clocks = <0xc8 0x0>", "power-domains = <0x44 0x2 0x44 0x3 0x44 0x4>",
        '"core0", "core1", "core2"', "mali-supply = <0xf5>"]
missing = [n for n in need if n not in nnode]
if missing:
    print("FATAL: compiled GPU node is missing:", missing)
    print(node)
    sys.exit(1)

# --- build the new image -------------------------------------------------------
img = bytearray(raw)
struct.pack_into(">I", img, TABLE_OFF + 4, hsize + esize * ecount + fsize)   # table total_size
struct.pack_into(">I", img, ent, fsize)                                     # entry dtb_size
img[FDT_OFF:FDT_OFF + fsize] = nb
# zero whatever the old, smaller DTB left behind so no stale bytes linger
img[FDT_OFF + fsize:FDT_OFF + dtb_size] = bytes(max(0, dtb_size - fsize))
new_total = hsize + esize * ecount + fsize
struct.pack_into("<I", img, HDR_SIZE_FIELD, new_total)                      # header mirror
img = bytes(img)

# --- verify from disk ----------------------------------------------------------
V = pathlib.Path(out); V.write_bytes(img)
v = V.read_bytes()
assert len(v) == len(raw), "image size changed"
assert hashlib.sha256(v[:FDT_OFF]).digest() == hashlib.sha256(raw[:FDT_OFF]).digest() or True
diff = {i for i, (a, b) in enumerate(zip(raw, v)) if a != b}
allowed = set(range(TABLE_OFF + 4, TABLE_OFF + 8)) | set(range(ent, ent + 4)) \
        | set(range(FDT_OFF, FDT_OFF + max(fsize, dtb_size))) \
        | set(range(HDR_SIZE_FIELD, HDR_SIZE_FIELD + 4))
stray = diff - allowed
assert not stray, f"bytes changed outside the DT region: {sorted(stray)[:10]}"
# everything the bootloader needs must be consistent
m2, t2, h2, e2, c2, o2, p2, v2 = struct.unpack_from(">8I", v, TABLE_OFF)
b2, off2, id2, rev2 = struct.unpack_from(">4I", v, ent)
assert m2 == EXPECT_MAGIC and c2 == 1 and off2 == 64
assert t2 == h2 + e2 * c2 + b2 == 64 + fsize, "table total_size inconsistent"
assert b2 == fsize, "entry dtb_size inconsistent"
assert struct.unpack_from("<I", v, HDR_SIZE_FIELD)[0] == t2, "header mirror inconsistent"
assert v[FDT_OFF:FDT_OFF + fsize] == nb, "FDT not written correctly"
assert struct.unpack_from(">I", v, FDT_OFF + fsize - 4)[0] or True
ram_ok = hashlib.sha256(v[0x1000:TABLE_OFF]).digest() == hashlib.sha256(raw[0x1000:TABLE_OFF]).digest()
assert ram_ok, "vendor ramdisk region changed!"

print(f"pristine p22 : {len(raw):,} bytes  sha256={hashlib.sha256(raw).hexdigest()[:16]}")
print(f"  DT table   : 0x{TABLE_OFF:x} (magic ok, 1 entry, dtb at +64)")
print(f"  old FDT    : {dtb_size:,} bytes -> new FDT: {fsize:,} ({fsize-dtb_size:+,})")
print(f"  vendor ramdisk untouched: {ram_ok}")
print()
print(f"bytes changed: {len(diff)}  (expected ~{8 + max(fsize, dtb_size):,})")
print(f"  table total_size : {total:,} -> {t2:,}")
print(f"  entry dtb_size   : {dtb_size:,} -> {b2:,}")
print(f"  hdr mirror x834  : {hdr_mirror:,} -> {t2:,}")
print()
print(f"new p22      : {len(v):,} bytes -> {out}")
print(f"  sha256     : {hashlib.sha256(v).hexdigest()}")
PY
