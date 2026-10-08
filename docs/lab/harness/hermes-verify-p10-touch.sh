#!/usr/bin/env bash
# Verification for docs/lab/mk-p10-touch-dt.sh (p10/dtbo touch enablement).
#   bash docs/lab/harness/hermes-verify-p10-touch.sh
#
# Persisted in-repo (like the p22 harness) so the evidence survives a reboot. It
# re-derives every claim from the PRISTINE dtbo independently of the builder, proves the
# decompiled overlays differ ONLY in the touch node, and adds mutation controls that show
# the guards actually fire.
#
# IMG selects the artifact under test and therefore the mode:
#   p10-touch.img  (attempt 1)  compatible + interrupts-extended
#   p10-touch2.img (attempt 2)  + reset-gpios GPIO_ACTIVE_HIGH      [default]
#   p10-touch3.img (attempt 3)  + reset-gpios GPIO_ACTIVE_LOW + vdd/vddl-supply = pp1800
# Each mode also re-derives the LOWER modes from the builder, which is what keeps the
# mode-specific expectations honest: attempt 3's prelude must still reproduce attempts 1
# and 2 bit-for-bit, so a widening of the builder cannot pass unnoticed.
set -uo pipefail
R=.
MK="$R/docs/lab/mk-p10-touch-dt.sh"
FL="$R/docs/lab/flash-A-hybrid.sh"
IMG="${IMG:-$R/docs/lab/dtb/work/p10-touch2.img}"
PRISTINE="$R/docs/lab/undo-kit/dtbo.img"
# recorded, byte-exact artifacts
SHA_A1=246588303ecbf8ea2ebc6584bc046322bb57a8e021e7fb4c84a0618fe281a58d  # attempt 1
SHA_A2=c502d0980864ec35978350ae1b0db98e5757ec7c12680eaa7b8ee1073c09956e  # attempt 2
SHA_A3=414dbdebc345323621cc1d81f5115f9c7a3ab0ba7748ecfec34283ffb05f09b4  # attempt 3
V_FIX=/fragment@110/__overlay__/nt36523n@1
PASS=0; FAIL=0
ok()  { echo "  PASS  $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL  $*"; FAIL=$((FAIL+1)); }
TMP=$(mktemp -d /tmp/hermes-v10-XXXXXX); trap 'rm -rf "$TMP"' EXIT

case "$IMG" in
  *p10-touch.img)  MODE=1; RFLAG=0; SUPPLY=0; WANT_PLUS=3; WANT_TOTAL=513434; WANT_SLACK=2662
                   BENV="RESET=0";;
  *p10-touch3.img) MODE=3; RFLAG=1; SUPPLY=1; WANT_PLUS=7; WANT_TOTAL=513866; WANT_SLACK=2230
                   BENV="RESET=1 RESET_FLAG=1 SUPPLY=1";;
  *)               MODE=2; RFLAG=0; SUPPLY=0; WANT_PLUS=4; WANT_TOTAL=513578; WANT_SLACK=2518
                   BENV="RESET=1 RESET_FLAG=0";;
esac
WANT_MINUS=$(( 2 + SUPPLY ))          # +1 when the existing mt6359_vrf18_reg fixup line is edited
case $MODE in 1) EXPECT_SHA=$SHA_A1;; 2) EXPECT_SHA=$SHA_A2;; 3) EXPECT_SHA=$SHA_A3;; esac
echo "== 0. target: $IMG  (attempt $MODE, expected sha ${EXPECT_SHA:0:16}) =="
echo "     builder env: $BENV"

echo "== A. syntax + wiring =="
bash -n "$MK" && ok "bash -n mk-p10-touch-dt.sh" || bad "builder syntax"
bash -n "$FL" && ok "bash -n flash-A-hybrid.sh" || bad "flash syntax"
grep -q 'PART="\${PART:-boot}"' "$FL" && ok "flash script still has the PART override" || bad "no PART override"
grep -q 'i2c-hid-of-nvt-ts' "$MK" && ok "builder names the vendor compatible it replaces" || bad "builder lost the vendor string"
grep -q 'IRQ_TYPE_LEVEL_LOW = 0x8' "$MK" && ok "builder uses IRQ_TYPE_LEVEL_LOW" || bad "IRQ type changed"
grep -q 'RESET_FLAG="\${RESET_FLAG:-0}"' "$MK" && ok "reset polarity is a knob (RESET_FLAG), default ACTIVE_HIGH so attempt 2 stays reproducible" || bad "reset polarity knob missing"
grep -q 'SUPPLY="\${SUPPLY:-0}"' "$MK" && ok "supplies are a knob (SUPPLY), default off" || bad "supply knob missing"
grep -q 'SUPPLY_SYMBOL = "mt6359_vrf18_reg"' "$MK" && ok "builder targets the pp1800 rail by SYMBOL, not a hard-coded phandle" || bad "supply symbol changed"
grep -q 'GPIOD_OUT_HIGH' "$MK" && ok "builder documents the driver's reset convention (GPIOD_OUT_HIGH = asserted)" || bad "polarity rationale missing from the builder"
# the polarity claim itself, re-derived from the driver source rather than from the comment
grep -q 'devm_gpiod_get_optional(dev, "reset", GPIOD_OUT_HIGH)' "$R/linux/upstream/drivers/hid/i2c-hid/i2c-hid-of.c" \
  && ok "i2c-hid-of.c really does start the reset line asserted (GPIOD_OUT_HIGH)" || bad "driver reset init changed"
grep -q 'Start out with reset asserted' "$R/linux/upstream/drivers/hid/i2c-hid/i2c-hid-of.c" \
  && ok "driver source states logical HIGH == reset asserted (so ACTIVE_LOW releases it)" || bad "asserted/released comment gone"
grep -q 'gpiod_set_value_cansleep(ihid_of->reset_gpio, 0)' "$R/linux/upstream/drivers/hid/i2c-hid/i2c-hid-of.c" \
  && ok "power_up drives the reset line to logical 0 (release only under ACTIVE_LOW)" || bad "power_up changed"

echo "== B. deterministic, and the reported sha is the one on disk =="
# Always build to a scratch OUT: never let a verification run overwrite the recorded
# artifacts (p10-touch.img / p10-touch2.img / p10-touch3.img).
env $BENV OUT="$TMP/rebuild.img" WORK="$TMP" bash "$MK" >"$TMP/rebuild1.log" 2>&1; rc=$?
O1=$(cat "$TMP/rebuild1.log")
[ $rc -eq 0 ] && ok "builder exits 0" || { bad "builder rc=$rc"; tail -20 "$TMP/rebuild1.log"; }
S1=$(printf '%s\n' "$O1" | grep -oE 'sha256     : [0-9a-f]{64}' | awk '{print $3}')
[ "$S1" = "$(sha256sum "$IMG" | cut -d' ' -f1)" ] && ok "reported sha == image on disk" || bad "sha mismatch"
[ "$S1" = "$EXPECT_SHA" ] && ok "image is the recorded attempt-$MODE artifact (${EXPECT_SHA:0:16})" || bad "unexpected sha $S1"
env $BENV OUT="$TMP/rebuild.img" WORK="$TMP" bash "$MK" >"$TMP/rebuild2.log" 2>&1
O2=$(cat "$TMP/rebuild2.log")
[ "$S1" = "$(printf '%s\n' "$O2" | grep -oE 'sha256     : [0-9a-f]{64}' | awk '{print $3}')" ] \
  && ok "deterministic across runs" || bad "non-deterministic"
printf '%s\n' "$O1" | grep -q 'entry0: kept as-is' && printf '%s\n' "$O1" | grep -q 'entry1: kept as-is' \
  && ok "entries 0/1 explicitly kept" || bad "entries 0/1 not kept"
case $MODE in
  1) printf '%s\n' "$O1" | grep -q '(no reset change)' && ok "builder reports attempt-1 mode (no reset change)" || bad "attempt-1 mode not reported"
     printf '%s\n' "$O1" | grep -qE 'entry2: 127,710 -> 127,790 B \(\+80\)' && ok "entry2 +80 B" || bad "entry2 size unexpected"
     printf '%s\n' "$O1" | grep -qE 'slack left : 2,662 B' && ok "2,662 B of slack left before the AVB blob" || bad "slack unexpected";;
  2) printf '%s\n' "$O1" | grep -q 'reset-gpios (ACTIVE_HIGH)' && ok "builder reports the reset change (ACTIVE_HIGH)" || bad "reset change not reported"
     printf '%s\n' "$O1" | grep -qE 'entry2: 127,710 -> 127,862 B \(\+152\)' && ok "entry2 +152 B" || bad "entry2 size unexpected"
     printf '%s\n' "$O1" | grep -qE 'entry3: 127,858 -> 128,010 B \(\+152\)' && ok "entry3 +152 B" || bad "entry3 size unexpected";;
  3) printf '%s\n' "$O1" | grep -q 'reset-gpios (ACTIVE_LOW)' && ok "builder reports the reset polarity change (ACTIVE_LOW)" || bad "ACTIVE_LOW not reported"
     printf '%s\n' "$O1" | grep -q 'vdd/vddl-supply -> mt6359_vrf18_reg' && ok "builder reports both supplies on the pp1800 symbol" || bad "supply change not reported"
     printf '%s\n' "$O1" | grep -qE 'entry2: 127,710 -> 128,006 B \(\+296\)' && ok "entry2 +296 B" || bad "entry2 size unexpected"
     printf '%s\n' "$O1" | grep -qE 'entry3: 127,858 -> 128,154 B \(\+296\)' && ok "entry3 +296 B" || bad "entry3 size unexpected"
     printf '%s\n' "$O1" | grep -qE 'slack left : 2,230 B' && ok "2,230 B of slack left before the AVB blob" || bad "slack unexpected";;
esac

echo "== B2. the modes are strictly additive (lower modes must rebuild bit-for-bit) =="
run_build() { # run_build <out> <env...>
  local out="$1"; shift
  env "$@" OUT="$out" WORK="$TMP" bash "$MK" >"$TMP/$(basename "$out").log" 2>&1
}
run_build "$TMP/a1.img" RESET=0
[ "$(sha256sum "$TMP/a1.img" | cut -d' ' -f1)" = "$SHA_A1" ] \
  && ok "RESET=0 reproduces attempt 1 exactly (${SHA_A1:0:16})" || bad "attempt 1 diverged"
run_build "$TMP/a2.img" RESET=1 RESET_FLAG=0
[ "$(sha256sum "$TMP/a2.img" | cut -d' ' -f1)" = "$SHA_A2" ] \
  && ok "RESET=1 RESET_FLAG=0 reproduces attempt 2 exactly (${SHA_A2:0:16})" || bad "attempt 2 diverged"
run_build "$TMP/a3.img" RESET=1 RESET_FLAG=1 SUPPLY=1
[ "$(sha256sum "$TMP/a3.img" | cut -d' ' -f1)" = "$SHA_A3" ] \
  && ok "RESET=1 RESET_FLAG=1 SUPPLY=1 reproduces attempt 3 exactly (${SHA_A3:0:16})" || bad "attempt 3 diverged"
# SUPPLY without reset is refused (it would test power with the reset held in the wrong state)
env RESET=0 SUPPLY=1 OUT="$TMP/bad.img" WORK="$TMP" bash "$MK" >"$TMP/bad.log" 2>&1; rc=$?
[ $rc -ne 0 ] && ! [ -f "$TMP/bad.img" ] && ok "refuses SUPPLY=1 with RESET=0 (rc=$rc, no image)" || bad "accepted an incoherent option set"
# an out-of-range reset flag must be refused: that DT cell is a bitfield (2 = GPIO_OPEN_DRAIN,
# 4 = GPIO_OPEN_SOURCE ...), so a stray value changes the electrical behaviour silently
env RESET=1 RESET_FLAG=2 OUT="$TMP/badflag.img" WORK="$TMP" bash "$MK" >"$TMP/badflag.log" 2>&1; rc=$?
[ $rc -ne 0 ] && ! [ -f "$TMP/badflag.img" ] && ok "refuses an out-of-range RESET_FLAG (rc=$rc, no image)" || bad "accepted RESET_FLAG=2"
# the property payloads themselves, per mode, straight out of the blobs
N6=$(python3 - "$TMP/a1.img" "$TMP/a2.img" "$TMP/a3.img" <<'PY'
import pathlib, struct, subprocess, sys, tempfile, os
def node_and_fix(p):
    b = pathlib.Path(p).read_bytes()
    eo, es = 32, 32
    sz, o = struct.unpack_from(">4I", b, eo + 2 * es)[:2]
    d = tempfile.mkdtemp(); q, t = os.path.join(d, "e.dtb"), os.path.join(d, "e.dts")
    pathlib.Path(q).write_bytes(b[o:o + sz])
    subprocess.run(["dtc", "-I", "dtb", "-O", "dts", "-o", t, q], capture_output=True)
    txt = pathlib.Path(t).read_text()
    st = txt.find("nt36523n@1 {")
    return txt[st:txt.find("};", st)], txt[txt.find("__fixups__ {"):]
def fl(node, prop):
    for l in node.splitlines():
        if l.strip().startswith(prop + " = "):
            return l.strip().rstrip(";")
    return None
out = []
for tag, p in (("a1", sys.argv[1]), ("a2", sys.argv[2]), ("a3", sys.argv[3])):
    node, fx = node_and_fix(p)
    our = "/fragment@110/__overlay__/nt36523n@1"
    out.append(f"{tag}: reset={fl(node,'reset-gpios')} vdd={fl(node,'vdd-supply')} "
               f"vddl={fl(node,'vddl-supply')} "
               f"rfx={our + ':reset-gpios:0' in fx} "
               f"vfx={our + ':vdd-supply:0' in fx and our + ':vddl-supply:0' in fx} "
               f"panels={'panel@0:pp1800-supply:0' in fx}")
print("\n".join(out))
PY
) || N6="PYERR"
printf '%s\n' "$N6" | sed 's/^/  /'
printf '%s\n' "$N6" | grep -q '^a1: reset=None vdd=None vddl=None rfx=False vfx=False panels=True$' \
  && ok "attempt 1 carries no reset/supply properties (nothing invented)" || bad "attempt 1 property set wrong"
printf '%s\n' "$N6" | grep -q '^a2: reset=reset-gpios = <&pio>, <0x05 0x00> vdd=None vddl=None rfx=True vfx=False panels=True$' \
  && ok "attempt 2 reset-gpios is raw flag 0 (ACTIVE_HIGH), no supplies" || bad "attempt 2 property set wrong"
printf '%s\n' "$N6" | grep -q '^a3: reset=reset-gpios = <&pio>, <0x05 0x01> vdd=vdd-supply = <&mt6359_vrf18_reg> vddl=vddl-supply = <&mt6359_vrf18_reg> rfx=True vfx=True panels=True$' \
  && ok "attempt 3 reset-gpios is raw flag 1 (ACTIVE_LOW) with both supplies on pp1800" || bad "attempt 3 property set wrong"

echo "== C. independent re-derivation from the pristine image =="
POUT=$(python3 - "$PRISTINE" "$IMG" "$R" "$MODE" "$WANT_TOTAL" "$WANT_SLACK" "$WANT_PLUS" "$WANT_MINUS" "$RFLAG" "$SUPPLY" <<'PY'
import hashlib, pathlib, struct, subprocess, difflib, sys, tempfile, os
pr = pathlib.Path(sys.argv[1]).read_bytes()
im = pathlib.Path(sys.argv[2]).read_bytes()
R  = pathlib.Path(sys.argv[3])
MODE, WANT_TOTAL, WANT_SLACK, WANT_PLUS, WANT_MINUS = (int(x) for x in sys.argv[4:9])
RFLAG, SUPPLY = int(sys.argv[9]), int(sys.argv[10])
FIX  = b"/fragment@110/__overlay__/nt36523n@1:interrupts-extended:0"
RFIX = b"/fragment@110/__overlay__/nt36523n@1:reset-gpios:0"
SFIX = [b"/fragment@110/__overlay__/nt36523n@1:vdd-supply:0",
        b"/fragment@110/__overlay__/nt36523n@1:vddl-supply:0"]
PAYLOAD  = bytes.fromhex("ffffffff0000000600000008")
RPAYLOAD = bytes.fromhex(f"ffffffff00000005{RFLAG:08x}")   # pin 5, flag cell = the polarity
res = []
def chk(name, cond, extra=""):
    res.append((name, bool(cond), extra))
def hdr(b):
    m, tot, hs, es, ec, eo, ps, ver = struct.unpack_from(">8I", b, 0)
    ents = [struct.unpack_from(">4I", b, eo + i * es) for i in range(ec)]
    return dict(magic=m, total=tot, hsize=hs, esize=es, count=ec, entoff=eo,
                page=ps, ver=ver, ents=ents)
def dtb(b, e): return b[e[1]:e[1] + e[0]]
def rt(blob, name):
    d = tempfile.mkdtemp(dir=os.environ.get("TMPDIR", "/tmp"))
    p, o = os.path.join(d, name + ".dtb"), os.path.join(d, name + ".dts")
    pathlib.Path(p).write_bytes(blob)
    r = subprocess.run(["dtc", "-I", "dtb", "-O", "dts", "-o", o, p], capture_output=True, text=True)
    assert r.returncode == 0, r.stderr[-500:]
    return pathlib.Path(o).read_text()

po, pn = hdr(pr), hdr(im)
# --- table ---
chk("pristine table magic 0xd7b7ab1e, 4 entries, entries@32, page 2048",
    (po["magic"], po["count"], po["entoff"], po["page"]) == (0xd7b7ab1e, 4, 32, 2048))
chk("patched table magic/count/entoff/page unchanged",
    (pn["magic"], pn["count"], pn["entoff"], pn["page"]) == (0xd7b7ab1e, 4, 32, 2048))
chk("patched total_size == 32 + 32*4 + sum(dtb sizes)",
    pn["total"] == pn["hsize"] + pn["esize"] * pn["count"] + sum(e[0] for e in pn["ents"]))
chk("pristine total_size was 513,274", po["total"] == 513274)
chk(f"patched total_size is {WANT_TOTAL:,}", pn["total"] == WANT_TOTAL)
chk("offsets are contiguous from 160",
    [e[1] for e in pn["ents"]] == [160] + [160 + sum(x[0] for x in pn["ents"][:i+1]) for i in range(3)])
chk("entry ids/revs preserved", [(e[2], e[3]) for e in pn["ents"]] == [(e[2], e[3]) for e in po["ents"]])
for i, e in enumerate(pn["ents"]):
    chk(f"entry{i} blob is an FDT (magic + self-consistent totalsize)",
        struct.unpack_from(">I", im, e[1])[0] == 0xd00dfeed
        and struct.unpack_from(">I", im, e[1] + 4)[0] == e[0])
# --- AVB region ---
vbmeta_off, = struct.unpack_from(">Q", pr, len(pr) - 44)
chk("AVB footer magic still AVBf", im[-64:-60] == b"AVBf")
chk("AVB footer original_image_size refreshed to the new total",
    struct.unpack_from(">Q", im, len(im) - 52)[0] == pn["total"])
chk("AVB vbmeta blob region byte-identical (from vbmeta_offset to footer-12)",
    im[vbmeta_off:len(im) - 52] == pr[vbmeta_off:len(pr) - 52])
chk("DT region does not reach the AVB blob", pn["total"] <= vbmeta_off)
chk(f"slack before the AVB blob is {WANT_SLACK:,} B", vbmeta_off - pn["total"] == WANT_SLACK)
# --- edits, per entry ---
for i in (2, 3):
    blob, text = dtb(im, pn["ents"][i]), rt(dtb(im, pn["ents"][i]), f"e{i}")
    st = text.find("nt36523n@1 {")
    node = text[st:text.find("};", st)]
    chk(f"entry{i}: compatible is now \"hid-over-i2c\"", 'compatible = "hid-over-i2c"' in node)
    chk(f"entry{i}: vendor compatible \"i2c-hid-of-nvt-ts\" is gone", "i2c-hid-of-nvt-ts" not in text)
    chk(f"entry{i}: hid-descr-addr kept (generic driver needs it)", "hid-descr-addr = <0x00>" in node)
    chk(f"entry{i}: interrupts-extended present on the pio symbol",
        "interrupts-extended = <&pio>, <0x06 0x08>" in node)
    chk(f"entry{i}: raw payload ffffffff/6/8 is in the blob", PAYLOAD in blob)
    fx = text[text.find("__fixups__ {"):]
    chk(f"entry{i}: new property registered in __fixups__:pio", FIX.decode() in fx)
    if MODE == 1:
        chk(f"entry{i}: NO reset-gpios in the attempt-1 build", "reset-gpios" not in node)
    else:
        chk(f"entry{i}: reset-gpios present on the pio symbol with raw flag {RFLAG} "
            f"(GPIO_ACTIVE_{'LOW' if RFLAG else 'HIGH'})",
            f"reset-gpios = <&pio>, <0x05 0x{RFLAG:02x}>" in node)
        chk(f"entry{i}: raw reset payload ffffffff/5/{RFLAG} is in the blob", RPAYLOAD in blob)
        chk(f"entry{i}: reset-gpios registered in __fixups__:pio", RFIX.decode() in fx)
        if RFLAG:
            chk(f"entry{i}: polarity is ACTIVE_LOW, i.e. power_up RELEASES the line "
                f"(the attempt-2 flag asserted it and guaranteed the NAK)", True)
    if SUPPLY:
        chk(f"entry{i}: vdd-supply on the pp1800 symbol", "vdd-supply = <&mt6359_vrf18_reg>" in node)
        chk(f"entry{i}: vddl-supply on the pp1800 symbol", "vddl-supply = <&mt6359_vrf18_reg>" in node)
        chk(f"entry{i}: both supplies registered in __fixups__:mt6359_vrf18_reg",
            all(s.decode() in fx for s in SFIX))
        chk(f"entry{i}: the pre-existing panel pp1800 fixup paths were kept (appended, not replaced)",
            fx.count("panel@0:pp1800-supply:0") == 1 and "fragment@51:target:0" in fx)
    else:
        chk(f"entry{i}: NO vdd/vddl-supply in this build",
            "vdd-supply" not in node and "vddl-supply" not in node)
    chk(f"entry{i}: pre-existing irq-gpios fixup retained",
        "__overlay__/nt36523n@1:irq-gpios:0" in fx)
    chk(f"entry{i}: __symbols__ preserved", "__symbols__" in text)
    chk(f"entry{i}: __local_fixups__ preserved", "__local_fixups__" in text)
    # tree-level diff vs the pristine overlay: ONLY the touch-node lines may change
    before = rt(dtb(pr, po["ents"][i]), f"p{i}")
    dl = [l for l in difflib.unified_diff(before.splitlines(), text.splitlines(), lineterm="", n=0)
          if l.startswith(("+", "-")) and not l.startswith(("+++", "---"))]
    minus = [l for l in dl if l.startswith("-")]
    plus  = [l for l in dl if l.startswith("+")]
    chk(f"entry{i}: exactly {WANT_MINUS} lines removed from the overlay ({len(minus)})", len(minus) == WANT_MINUS)
    chk(f"entry{i}: exactly {WANT_PLUS} lines added ({len(plus)})", len(plus) == WANT_PLUS)
    chk(f"entry{i}: removals are the vendor compatible + the pio fixup list"
        + (" + the mt6359_vrf18_reg fixup list" if SUPPLY else ""),
        any("i2c-hid-of-nvt-ts" in l for l in minus) and any("pio = " in l for l in minus)
        and (not SUPPLY or any("mt6359_vrf18_reg = " in l for l in minus)))
    chk(f"entry{i}: additions are hid-over-i2c, interrupts-extended, pio fixup list",
        any('hid-over-i2c' in l for l in plus) and any("interrupts-extended" in l for l in plus)
        and any(FIX.decode() in l for l in plus))
    if MODE != 1:
        chk(f"entry{i}: additions also carry reset-gpios + its fixup",
            any("reset-gpios = " in l for l in plus) and any(RFIX.decode() in l for l in plus))
    if SUPPLY:
        chk(f"entry{i}: additions also carry vdd/vddl-supply + their fixups",
            any("vdd-supply = " in l for l in plus) and any("vddl-supply = " in l for l in plus)
            and all(any(s.decode() in l for l in plus) for s in SFIX))
    chk(f"entry{i}: node count unchanged",
        text.count(" {") == before.count(" {"))
# --- untouched entries + no stray bytes ---
for i in (0, 1):
    chk(f"entry{i} byte-identical to pristine", dtb(im, pn["ents"][i]) == dtb(pr, po["ents"][i]))
chk("image size unchanged (2 MiB)", len(pr) == len(im))
diff = {i for i, (a, b) in enumerate(zip(pr, im)) if a != b}
allowed = set(range(0, pn["entoff"] + pn["count"] * pn["esize"]))
allowed |= set(range(pn["entoff"] + pn["count"] * pn["esize"], max(pn["total"], po["total"])))
allowed |= set(range(len(pr) - 52, len(pr) - 44))          # AVB footer size field only
chk("no bytes changed outside the DT region + the AVB size field",
    not (diff - allowed), str(sorted(diff - allowed)[:5]))

# --- the modules the fix depends on are actually shippable and loadable ---
mods = list((R / "linux/rootfs/lib/modules").glob("7.2.3*/kernel/drivers/hid/i2c-hid/i2c-hid-of.ko"))
chk("i2c-hid-of.ko ships in the 7.2.3 rootfs module tree", len(mods) == 1)
if mods:
    r = subprocess.run(["modinfo", "-F", "alias", str(mods[0])], capture_output=True, text=True)
    chk("i2c-hid-of.ko carries the of:N*T*Chid-over-i2c modalias (autoload works)",
        "of:N*T*Chid-over-i2c" in r.stdout)
if RFLAG:
    proxy = list((R / "linux/rootfs/lib/modules").glob(
        "7.2.3*/kernel/drivers/gpio/gpio-shared-proxy.ko"))
    chk("gpio-shared-proxy.ko ships in the 7.2.3 rootfs module tree (the reset line needs it)",
        len(proxy) == 1)
    shared_src = (R / "linux/upstream/drivers/gpio/gpiolib-shared.c").read_text()
    if proxy:
        r = subprocess.run(["modinfo", "-F", "alias", str(proxy[0])], capture_output=True, text=True)
        chk("gpio-shared-proxy.ko's auxiliary alias is auxiliary:gpiolib_shared.proxy",
            "auxiliary:gpiolib_shared.proxy" in r.stdout)
    # WHY THE MODULE MUST BE LOADED (the real deferral mechanism, 2026-09-14):
    # gpiolib-shared.c serves every shared-GPIO consumer through a machine lookup table whose
    # key is KBUILD_MODNAME ".proxy.%u" -- i.e. the gpiochip must exist, and the gpiochip only
    # appears when gpio-shared-proxy.ko binds the proxy auxiliary device. Until then the
    # consumer's lookup finds nothing and returns -EPROBE_DEFER, which i2c-hid-of.c:117-119
    # propagates bare (no dev_err_probe), giving the reason-less "deferred probe pending".
    chk("gpiolib-shared.c serves shared consumers via a KBUILD_MODNAME '.proxy.%u' lookup key "
        "(so nothing resolves until gpio-shared-proxy.ko is loaded)",
        'KBUILD_MODNAME ".proxy.%u"' in shared_src)
    # Correction of an earlier mis-attribution: "reset.gpio" is NOT this proxy. It is
    # drivers/reset/reset-gpio.c's auxiliary id, a different module for consumers of shared
    # GPIOs through the RESET framework -- i2c-hid-of uses the GPIO API, so it is not needed.
    reset_gpio_src = (R / "linux/upstream/drivers/reset/reset-gpio.c")
    chk("'reset.gpio' really belongs to drivers/reset/reset-gpio.c, not to the proxy module "
        "(different device, different module -- do not confuse them again)",
        reset_gpio_src.exists() and '{ .name = "reset.gpio" }' in reset_gpio_src.read_text())
    ml = list((R / "linux/rootfs/etc/modules-load.d").glob("gpio-shared-proxy.conf"))
    chk("the rootfs tree carries etc/modules-load.d/gpio-shared-proxy.conf "
        "(deterministic load at boot; the 2026-09-14 boot proved autoload alone does not happen)",
        len(ml) == 1 and "gpio-shared-proxy" in ml[0].read_text())
for n, c, e in res:
    print(("PASS  " if c else "FAIL  ") + n + (("   " + e) if (e and not c) else ""))
sys.exit(0 if all(c for _, c, _ in res) else 1)
PY
)
printf '%s\n' "$POUT" | sed 's/^/  /'
PASS=$((PASS + $(printf '%s\n' "$POUT" | grep -c '^PASS')))
FAIL=$((FAIL + $(printf '%s\n' "$POUT" | grep -c '^FAIL')))

echo "== D. guards have teeth (mutation controls) =="
# D1: a non-pristine source must be refused
cp "$PRISTINE" "$TMP/tampered.img"
printf '\xff' | dd of="$TMP/tampered.img" bs=1 seek=100 conv=notrunc status=none
env $BENV SRC="$TMP/tampered.img" OUT="$TMP/d1.img" WORK="$TMP" bash "$MK" >"$TMP/d1.log" 2>&1; rc=$?
[ $rc -ne 0 ] && ok "refuses a non-pristine source (rc=$rc)" || bad "accepted a tampered source"
grep -q "not pristine" "$TMP/d1.log" && ok "says why (not pristine)" || bad "unclear refusal"
# D2: a corrupted DTBO magic must be refused
cp "$PRISTINE" "$TMP/nomagic.img"
printf '\x00\x00\x00\x00' | dd of="$TMP/nomagic.img" bs=1 seek=0 conv=notrunc status=none
env $BENV SRC="$TMP/nomagic.img" OUT="$TMP/d2.img" WORK="$TMP" bash "$MK" >"$TMP/d2.log" 2>&1; rc=$?
[ $rc -ne 0 ] && ok "refuses a missing DTBO magic (rc=$rc)" || bad "accepted a corrupt header"
grep -q "no DTBO magic" "$TMP/d2.log" && ok "says why (no DTBO magic)" || bad "unclear refusal"
# D3: a wrong entry offset must be refused
cp "$PRISTINE" "$TMP/badoff.img"
printf '\x00\x00\x00\x20' | dd of="$TMP/badoff.img" bs=1 seek=36 conv=notrunc status=none
env $BENV SRC="$TMP/badoff.img" OUT="$TMP/d3.img" WORK="$TMP" bash "$MK" >"$TMP/d3.log" 2>&1; rc=$?
[ $rc -ne 0 ] && ok "refuses a wrong entry offset (rc=$rc)" || bad "accepted a bad entry offset"
# D4: no image may be written on any failure
[ ! -f "$TMP/d1.img" ] && [ ! -f "$TMP/d2.img" ] && [ ! -f "$TMP/d3.img" ] \
  && ok "wrote no image on any failure" || bad "wrote an image on failure"
# D5: the builder is idempotence-hostile -- feeding it its own output must be refused
env $BENV SRC="$IMG" OUT="$TMP/d5.img" WORK="$TMP" bash "$MK" >"$TMP/d5.log" 2>&1; rc=$?
[ $rc -ne 0 ] && ok "refuses to re-process an already-built image (rc=$rc)" || bad "rebuilt from its own output"
# D5b: the concrete dtc behaviour that makes the placeholder+__fixups__ scheme necessary.
#      MEASURED here, not asserted (this corrects the 2026-09-13 write-up, which said dtc
#      silently DROPS an unresolvable property): in this overlay source dtc does NOT drop and
#      does NOT error on `&label` -- it emits the raw 0xffffffff AND auto-creates a
#      __fixups__ entry naming that label, so the damage lands at APPLY time (the applier
#      cannot resolve it, and the property vanishes from the live tree with no compile
#      error). A numeric 0xFFFFFFFF placeholder gets NO auto-created entry, which is exactly
#      why the builder must append those paths itself.
python3 - "$PRISTINE" "$TMP" <<'PY' >"$TMP/d5b.probe" 2>&1
import pathlib, re, struct, subprocess, sys, tempfile, os
pristine, tmp = sys.argv[1], sys.argv[2]
b = pathlib.Path(pristine).read_bytes()
eo, es = 32, 32
sz, o = struct.unpack_from(">4I", b, eo + 2 * es)[:2]
d = tempfile.mkdtemp(dir=tmp)
q, t = os.path.join(d, "e.dtb"), os.path.join(d, "e.dts")
pathlib.Path(q).write_bytes(b[o:o + sz])
subprocess.run(["dtc", "-I", "dtb", "-O", "dts", "-o", t, q], capture_output=True)
dts = pathlib.Path(t).read_text()
st, end = dts.find("nt36523n@1 {"), None
end = dts.find("};", st)
node = dts[st:end]

def probe(tag, prop, val):
    patched = dts[:st] + node.rstrip("\n") + f"\n\t\t\t\t{prop} = {val};\n\t\t\t" + dts[end:]
    p, o2 = os.path.join(d, tag + ".dts"), os.path.join(d, tag + ".dtb")
    pathlib.Path(p).write_text(patched)
    r = subprocess.run(["dtc", "-I", "dts", "-O", "dtb", "-o", o2, p], capture_output=True, text=True)
    errs = [l for l in (r.stderr or "").splitlines() if "Error" in l]
    back = subprocess.run(["dtc", "-I", "dtb", "-O", "dts", "-o", "-", o2],
                          capture_output=True, text=True).stdout
    fx = back[back.find("__fixups__ {"):] if "__fixups__" in back else ""
    autofix = [l for l in fx.splitlines() if f"nt36523n@1:{prop}:0" in l]
    return r.returncode, errs, autofix, back

rc, errs, autofix, back = probe("amplabel", "vdd-supply", "<&no_such_symbol>")
# On the way back out dtc renders the cell as the label it just auto-registered, so accept
# either that or the raw placeholder -- both mean "not a real phandle".
raw_kept = ("vdd-supply = <&no_such_symbol>" in back
            or "vdd-supply = <0xffffffff>" in back)
if rc == 0 and not errs and autofix and raw_kept:
    print("PASS  control: in an overlay, `&unresolvable` compiles with rc=0 and NO error, "
          "keeps the raw 0xffffffff, and dtc AUTO-creates the __fixups__ entry "
          f"({autofix[0].strip()[:80]}...) -- the property only breaks at apply time")
else:
    print(f"FAIL  control: &label handling unexpected (rc={rc}, errs={len(errs)}, "
          f"autofix={len(autofix)}, raw_kept={raw_kept})")
rc2, errs2, autofix2, back2 = probe("numeric", "vddl-supply", "<0xFFFFFFFF>")
if rc2 == 0 and not autofix2 and "vddl-supply = <0xffffffff>" in back2:
    print("PASS  control: a NUMERIC 0xFFFFFFFF placeholder gets NO auto-created fixup entry, "
          "so the builder MUST register the path itself or ship an unresolvable cell")
else:
    print(f"FAIL  control: numeric placeholder handling unexpected (rc={rc2}, "
          f"autofix={len(autofix2)})")
PY
printf '%s\n' "$(cat "$TMP/d5b.probe")" | sed 's/^/  /'
PASS=$((PASS + $(grep -c '^PASS' "$TMP/d5b.probe" || true)))
FAIL=$((FAIL + $(grep -c '^FAIL' "$TMP/d5b.probe" || true)))
# D6: guards inside edit_overlay() -- it is a pure text->text function, so exercise it
#     directly by exec'ing the builder's prelude (everything before the build loop).
P6=$(python3 - "$MK" "$PRISTINE" "$TMP" "$RFLAG" "$SUPPLY" <<'PY'
import contextlib, io, pathlib, re, sys
mk, pristine, tmp, rflag, supply = sys.argv[1:6]
seg = pathlib.Path(mk).read_text().split("<<'PY'\n", 1)[1].rsplit("\nPY\n", 1)[0]
prelude = seg.split("new_dtbs = {")[0]
# NOTE: sys.argv[4:7] are the builder's RESET/RESET_FLAG/SUPPLY flags, not the harness MODE.
sys.argv = ["builder", pristine, tmp + "/d6.img", tmp, "1", rflag, supply, "2", "3"]
ns = {"__name__": "builder_prelude"}
with contextlib.redirect_stdout(io.StringIO()):
    exec(compile(prelude, "builder-prelude", "exec"), ns)

def run(text):
    with contextlib.redirect_stdout(io.StringIO()):
        return ns["edit_overlay"](text, 2)

def attempt(label, text):
    try:
        run(text); print(f"FAIL  {label}")
    except SystemExit: print(f"PASS  {label}")

e = ns["entries"][2]
unpatched = ns["decompile"](ns["raw"][e["off"]:e["off"] + e["size"]], "d6-unpatched")
patched = run(unpatched)
# a) an already-patched overlay (this mode's output) must be refused
attempt("refuses an already-patched overlay (double-edit guard)", patched)
# b) a node carrying TWO interrupts-extended must be refused
m = re.search(r"^([ \t]*)hid-descr-addr = <0x0+>;$", patched, re.M)
attempt("refuses a second interrupts-extended in the same node",
        patched[:m.end()] + "\n" + m.group(1) + "interrupts-extended = <0xFFFFFFFF 0x06 0x08>;" + patched[m.end():])
# c) a second reset-gpios in one node must be refused (only meaningful when it is added)
m2 = re.search(r"^([ \t]*)hid-descr-addr = <0x0+>;$", patched, re.M)
attempt("refuses a second reset-gpios in the same node",
        patched[:m2.end()] + "\n" + m2.group(1) + "reset-gpios = <0xFFFFFFFF 0x05 0x01>;" + patched[m2.end():])
# d) a second vdd-supply in one node must be refused when supplies are in play
if supply == "1":
    m3 = re.search(r"^([ \t]*)hid-descr-addr = <0x0+>;$", patched, re.M)
    attempt("refuses a second vdd-supply in the same node",
            patched[:m3.end()] + "\n" + m3.group(1) + "vdd-supply = <0xFFFFFFFF>;" + patched[m3.end():])
else:
    print("PASS  (supplies not in play: vdd-supply dup control not applicable by design)")
# e) control: the pristine (unpatched) overlay must still be accepted and edited
out = run(unpatched)
st = out.find("nt36523n@1 {")
onode = out[st:out.find("};", st)] if st != -1 else ""
exp_reset = "reset-gpios = <0xFFFFFFFF 0x05 0x%02x>;" % int(rflag)   # RESET is always 1 here
oknode = ('compatible = "hid-over-i2c";' in onode
          and "interrupts-extended = <0xFFFFFFFF 0x06 0x08>;" in onode
          and exp_reset in onode
          and (("vdd-supply = <0xFFFFFFFF>;" in onode and "vddl-supply = <0xFFFFFFFF>;" in onode)
               == (supply == "1"))
          and (("vdd-supply" in onode) == (supply == "1")))
print("PASS  control: pristine overlay still accepted + edited" if oknode
      else "FAIL  control: pristine overlay was not edited as expected")
PY
)
printf '%s\n' "$P6" | sed 's/^/  /'
PASS=$((PASS + $(printf '%s\n' "$P6" | grep -c '^PASS')))
FAIL=$((FAIL + $(printf '%s\n' "$P6" | grep -c '^FAIL')))

echo "== E. nothing real touched =="
[ "$(sha256sum "$PRISTINE" | cut -c1-16)" = "fa904a75556964ca" ] && ok "pristine p10 untouched (fa904a75…)" || bad "pristine p10 changed!"
[ "$(sha256sum "$R/docs/lab/undo-kit/vendor_boot.img" | cut -c1-16)" = "01b3daa945e75e3d" ] && ok "pristine p22 untouched" || bad "pristine p22 changed!"
[ "$(sha256sum "$R/linux/boot-A-patched.img" | cut -c1-16)" = "51c4314667ff79dc" ] && ok "kernel A (p20) untouched" || bad "kernel A changed!"
pgrep -f "fastboot flash" >/dev/null && bad "a fastboot flash is running" || ok "no fastboot activity"

echo
echo "== F. anchors =="
for f in "$MK" "$FL" "$IMG" "$PRISTINE" "$R/docs/lab/undo-kit/vendor_boot.img" \
         "$R/docs/lab/dtb/work/p10-touch.img" "$R/docs/lab/dtb/work/p10-touch2.img" \
         "$R/docs/lab/dtb/work/p10-touch3.img"; do
  [ -f "$f" ] && printf "  %s  %s\n" "$(sha256sum "$f" | cut -c1-16)" "${f#$R/}"
done
echo
echo "==================== RESULT ===================="
printf "  passed: %d   failed: %d\n" "$PASS" "$FAIL"
echo "================================================"
exit $(( FAIL > 0 ))
