#!/usr/bin/env bash
# Ad-hoc verification for docs/lab/mk-p22-gpu-dt.sh + the PART override in
# docs/lab/flash-A-hybrid.sh. Retained for reproducibility:
#   bash /tmp/hermes-verify-p22-gpu.sh
#
# No canonical suite exists in this project (root is plain files; linux/upstream is the only
# git tree), so this is a focused temporary harness. It re-derives the DT-table fixups from
# the pristine image independently of the builder, proves the decompiled tree differs ONLY
# in the GPU node, and adds mutation controls that show the guards fire.
set -uo pipefail
R=.
MK="$R/docs/lab/mk-p22-gpu-dt.sh"
FL="$R/docs/lab/flash-A-hybrid.sh"
IMG="$R/docs/lab/dtb/work/p22-gpu-fixed.img"
PRISTINE="$R/docs/lab/undo-kit/vendor_boot.img"
PASS=0; FAIL=0
ok()  { echo "  PASS  $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL  $*"; FAIL=$((FAIL+1)); }
TMP=$(mktemp -d /tmp/hermes-v22-XXXXXX); trap 'rm -rf "$TMP"' EXIT

echo "== A. syntax =="
bash -n "$MK" && ok "bash -n mk-p22-gpu-dt.sh" || bad "builder syntax"
bash -n "$FL" && ok "bash -n flash-A-hybrid.sh" || bad "flash syntax"
grep -q 'PART="${PART:-boot}"' "$FL" && ok "flash script has PART override (default boot)" || bad "no PART override"
grep -q '"$FB" flash "$PART" "$IMG"' "$FL" && ok "flash uses \$PART, not a hardcoded partition" || bad "flash still hardcodes partition"

echo "== B. deterministic + reported sha matches disk =="
O1=$(bash "$MK" 2>&1); rc=$?
[ $rc -eq 0 ] && ok "builder exits 0" || bad "builder rc=$rc"
S1=$(printf '%s\n' "$O1" | grep -oE 'sha256     : [0-9a-f]{64}' | awk '{print $3}')
[ "$S1" = "$(sha256sum "$IMG" | cut -d' ' -f1)" ] && ok "reported sha == image on disk" || bad "sha mismatch"
O2=$(bash "$MK" 2>&1)
[ "$S1" = "$(printf '%s\n' "$O2" | grep -oE 'sha256     : [0-9a-f]{64}' | awk '{print $3}')" ] \
  && ok "deterministic across runs" || bad "non-deterministic"
printf '%s\n' "$O1" | grep -q "table total_size : 190,244 -> 190,391" && ok "sizes as expected" || bad "unexpected sizes"

echo "== C. independent re-derivation from the pristine image =="
python3 - "$PRISTINE" "$IMG" <<'PY'
import hashlib, pathlib, struct, subprocess, difflib, sys, tempfile, os
pr, im = (pathlib.Path(x).read_bytes() for x in sys.argv[1:3])
T, F = 0x3DD000, 0x3DD040
checks = []

def chk(name, cond, extra=""):
    checks.append((name, bool(cond), extra))

def table(b):
    m, tot, hs, es, ec, eo, ps, ver = struct.unpack_from(">8I", b, T)
    ent = T + eo
    ds, do, i, r = struct.unpack_from(">4I", b, ent)
    return dict(magic=m, total=tot, hsize=hs, esize=es, count=ec, entoff=eo,
                page=ps, ver=ver, dsize=ds, doff=do, ent=ent)

po, pn = table(pr), table(im)
chk("pristine table total_size == 64 + fdt (190,244)", po["total"] == 64 + po["dsize"])
chk("patched table total_size == 64 + fdt (190,391)", pn["total"] == 64 + pn["dsize"])
chk("patched total_size == hsize+esize*count+dsize",
    pn["total"] == pn["hsize"] + pn["esize"] * pn["count"] + pn["dsize"])
chk("patched table magic intact", pn["magic"] == 0xd7b7ab1e)
chk("entry dtb_offset still 64", pn["doff"] == 64)
chk("vendor_boot hdr mirror @0x834 == table total_size",
    struct.unpack_from("<I", im, 0x834)[0] == pn["total"])
chk("FDT magic present at dtb offset", struct.unpack_from(">I", im, F)[0] == 0xd00dfeed)
chk("FDT totalsize == entry dtb_size", struct.unpack_from(">I", im, F + 4)[0] == pn["dsize"])

# vendor ramdisk region byte-identical (0x1000 .. table start)
chk("vendor ramdisk region byte-identical", pr[0x1000:T] == im[0x1000:T])
# vendor_boot header (page 0) identical apart from the size mirror
h = [i for i in range(0x1000) if pr[i] != im[i]]
# only the low byte(s) of the mirror need change (190,244 -> 190,391 differ in one byte),
# so assert every differing byte lies INSIDE the mirror field, not that all 4 differ
chk(f"vendor_boot header differs ONLY inside the size mirror ({len(h)} bytes)", set(h) <= set(range(0x834, 0x838)), str(h[:8]))
# no stray changes outside the DT region
diff = {i for i, (a, b) in enumerate(zip(pr, im)) if a != b}
allowed = set(range(T, T + 8)) | set(range(pn["ent"], pn["ent"] + 4)) \
        | set(range(F, F + max(pn["dsize"], po["dsize"]))) | set(range(0x834, 0x838))
chk("no bytes changed outside the DT region", not (diff - allowed), str(sorted(diff - allowed)[:5]))
chk("image size unchanged", len(pr) == len(im))

# THE decisive check: decompiled trees differ only in the GPU node
td = tempfile.mkdtemp()
def rt(b, name):
    p = os.path.join(td, name + ".dtb"); o = os.path.join(td, name + ".dts")
    pathlib.Path(p).write_bytes(b)
    r = subprocess.run(["dtc", "-I", "dtb", "-O", "dts", "-o", o, p], capture_output=True, text=True)
    assert r.returncode == 0
    return pathlib.Path(o).read_text().splitlines()
a = rt(pr[F:F + po["dsize"]], "o")
b = rt(im[F:F + pn["dsize"]], "n")
dl = [l for l in difflib.unified_diff(a, b, lineterm="", n=0) if l.startswith(("+", "-")) and not l.startswith(("+++", "---"))]
minus = [l for l in dl if l.startswith("-")]
plus  = [l for l in dl if l.startswith("+")]
chk(f"only 2 lines removed from the tree ({len(minus)})", len(minus) == 2)
chk(f"only 6 lines added to the tree ({len(plus)})", len(plus) == 6)
chk("removed lines are the GPU node's compatible + interrupt-names",
    all(("compatible" in l or "interrupt-names" in l) for l in minus))
chk("added lines are exactly the GPU properties",
    all(any(k in l for k in ("compatible", "interrupt-names", "clocks", "power-domain",
                             "mali-supply")) for l in plus))
chk("__symbols__ preserved", b"__symbols__" in im[F:F + pn["dsize"]])
chk("node count unchanged",
    im[F:F + pn["dsize"]].count(b"\x00\x00\x00\x01") == pr[F:F + po["dsize"]].count(b"\x00\x00\x00\x01"))

for n, c, e in checks:
    print(("  PASS  " if c else "  FAIL  ") + n + (("   " + e) if (e and not c) else ""))
sys.exit(0 if all(c for _, c, _ in checks) else 1)
PY
[ $? -eq 0 ] && PASS=$((PASS+17)) || bad "re-derivation"

echo "== D. guards have teeth (mutation controls) =="
# D1: a tampered source (not pristine) must be refused
cp "$PRISTINE" "$TMP/tampered.img"
printf '\xff' | dd of="$TMP/tampered.img" bs=1 seek=100 conv=notrunc status=none
SRC_VB="$TMP/tampered.img" OUT="$TMP/d1.img" bash "$MK" >"$TMP/d1.log" 2>&1; rc=$?
[ $rc -ne 0 ] && ok "refuses a non-pristine source (rc=$rc)" || bad "accepted a tampered source"
grep -q "not pristine" "$TMP/d1.log" && ok "says why (not pristine)" || bad "unclear refusal"
# D2: a corrupted DT-table magic must be refused
cp "$PRISTINE" "$TMP/nomagic.img"
printf '\x00\x00\x00\x00' | dd of="$TMP/nomagic.img" bs=1 seek=$((0x3DD000)) conv=notrunc status=none
SRC_VB="$TMP/nomagic.img" OUT="$TMP/d2.img" bash "$MK" >"$TMP/d2.log" 2>&1; rc=$?
[ $rc -ne 0 ] && ok "refuses a missing DT-table magic (rc=$rc)" || bad "accepted a corrupt table"
# D3: a bad dtb_offset must be refused
cp "$PRISTINE" "$TMP/badoff.img"
printf '\x00\x00\x00\x20' | dd of="$TMP/badoff.img" bs=1 seek=$((0x3DD024)) conv=notrunc status=none
SRC_VB="$TMP/badoff.img" OUT="$TMP/d3.img" bash "$MK" >"$TMP/d3.log" 2>&1; rc=$?
[ $rc -ne 0 ] && ok "refuses a wrong entry dtb_offset (rc=$rc)" || bad "accepted a bad offset"
[ ! -f "$TMP/d1.img" ] && [ ! -f "$TMP/d2.img" ] && [ ! -f "$TMP/d3.img" ] \
  && ok "wrote no image on any failure" || bad "wrote an image on failure"

echo "== E. nothing real touched =="
[ "$(sha256sum "$PRISTINE" | cut -c1-16)" = "01b3daa945e75e3d" ] && ok "pristine p22 untouched (01b3daa9…)" || bad "pristine changed!"
[ "$(sha256sum "$R/linux/boot-ourkern-min.img" | cut -c1-16)" = "c620376ae6cac80a" ] && ok "kernel A untouched" || bad "kernel A changed"
pgrep -af "fastboot" | grep -v pgrep | grep -v "bash -c" >/dev/null && bad "fastboot running" || ok "no fastboot activity"

echo
echo "== F. anchors =="
for f in "$MK" "$FL" "$IMG" "$PRISTINE" "$R/docs/lab/dtb/work/p22-gpu-fixed.dts"; do
  printf "  %s  %s\n" "$(sha256sum "$f" | cut -c1-16)" "${f#$R/}"
done
echo
echo "==================== RESULT ===================="
printf "  passed: %d   failed: %d\n" "$PASS" "$FAIL"
echo "================================================"
exit $(( FAIL > 0 ))
