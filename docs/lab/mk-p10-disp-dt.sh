#!/bin/bash
# mk-p10-disp-dt.sh — p10 (dtbo) with the touch fixes PLUS the display-card gate fix.
#
# Touch baseline is attempt 3 exactly (RESET=1 RESET_FLAG=1 SUPPLY=1, i.e. hid-over-i2c
# + interrupts-extended + ACTIVE_LOW reset + vdd/vddl on pp1800). This builder is
# single-purpose: those values are FORCED so the touch half stays bit-identical to
# docs/lab/dtb/work/p10-touch3.img (sha 414dbdebc3453236) apart from the display
# fragments below. mk-p10-touch-dt.sh remains the canonical touch builder; this file
# must never be used to reproduce the touch-only images.
#
# WHY THE DISPLAY FRAGMENTS
# -------------------------
# Kernel A (boot-A-patched.img) already retargets the display driver tables from
# mt8195-* to Amazon's mt8188-* names by same-length binary swap (group "disp"), so the
# ovl/rdma/color/ccorr/aal/gamma/dsi0 components all match and bind, and the adaptor
# resolves merge nodes to type MERGE. The card still does not appear because the DRM
# master for vdosys0 (.3.auto) returns 0 early from mtk_drm_bind() until ALL mmsys
# privs are bound (mtk_drm_get_all_drm_priv, mmsys_dev_num=2), and the vdosys1 master
# (.5.auto) can never bind: its ext path needs the ovl-adaptor plus merge5, and the
# adaptor's probe finds zero usable children on the vendor DT —
#   merge0/merge5 resolve to type MERGE but alias 0/5 have no comp_matches entry
#     (table covers MERGE alias 1-4 only) -> "Skipping unknown component";
#   disp_ethdr has no driver (table wants mt8195-disp-ethdr, DT says mt8188) and no
#     alias at all;
#   padding / vdo1-rdma nodes do not exist (vendor folds them into disp_pseudo_ovl0).
# The minimum that unblocks the adaptor is ONE claimable child: the ethdr, via
#   compatible = "mediatek,mt8195-disp-ethdr", "mediatek,mt8188-disp-ethdr"
#     (dual keeps kernel A's mt8188 match working; stock tables match the first), and
#   /aliases/ethdr0 = "/disp_ethdr@1c114000"
#     (adaptor's private_comp_stem for ETHDR is "ethdr"; comp_matches has ETHDR0 alias 0).
# The merge dual-compatibles are included too: harmless under kernel A (its patched
# table matches the second string; of_match is order-independent across table entries)
# and required by stock tables. All three display overrides use target-path (plain
# strings, resolved by path at apply time) so no new __fixups__ symbols are needed;
# the alias addition rides target-path "/" the same way.
#
# WHY
# ---
# The touch controller is HID-over-I2C on i2c0:
#   nt36523n@1  compatible = "i2c-hid-of-nvt-ts"   <- Novatek vendor name, no mainline driver
#               hid-descr-addr = <0x0>
#               irq-gpios = <&pio 6 0>             <- vendor property, NOT `interrupts`
#               novatek,reset-gpio = <&pio 5 0>
# Two DT problems, both fixed here:
#
#  1. compatible.  The tree's generic driver (drivers/hid/i2c-hid/i2c-hid-of.c) has exactly
#     one OF entry, { .compatible = "hid-over-i2c" }, and it reads `hid-descr-addr` from DT
#     (probe fails with -ENODEV without it) plus `post-power-on-delay-ms` (also present).
#     The vendor-specific entries live in i2c-hid-of-elan.c and are NOT usable as a rename
#     target: all three hardcode hid_descriptor_address = 0x0001 and main_supply_name
#     "vcc33", while this node says hid-descr-addr = <0x0>.  Module autoload is fine --
#     i2c-hid-of.ko carries alias of:N*T*Chid-over-i2c* and ships in the p26 rootfs.
#
#  2. IRQ.  i2c_hid_probe() calls i2c_hid_init_irq() unconditionally
#     (i2c-hid-core.c:1297) and that does request_threaded_irq(client->irq, ...), which
#     fails outright when client->irq == 0.  The node has no `interrupts`, only the vendor
#     `irq-gpios`, so we add the interrupt the vendor GPIO implies:
#         interrupts-extended = <&pio 6 IRQ_TYPE_LEVEL_LOW>       (IRQ_TYPE_LEVEL_LOW == 8)
#
#     In a decompiled overlay the external phandle is the placeholder 0xFFFFFFFF, and the
#     real value is patched in by the overlay applier from __fixups__.  So the new property
#     must ALSO be registered under __fixups__:pio -- otherwise the placeholder survives
#     into the applied tree and the interrupt is garbage.  This builder does both, and
#     asserts the fragment@110 path it registers actually exists.
#
# ATTEMPT 1 RESULT ON HARDWARE (2026-09-13): both changes landed and are visible in the live
# tree -- compatible = "hid-over-i2c", and interrupts-extended resolved through __fixups__ to
# phandle 0x16 (pinctrl@10005000) + irq 6 + type 8.  i2c_hid_of then matched on modalias
# of:Nnt36523nT(null)Chid-over-i2c and reached probe (`i2c_hid_of 0-0001: supply vdd not
# found, using dummy regulator` x2), but the manual bind returned ENXIO -- the i2c "no ACK"
# error -- so the controller did not answer the HID descriptor read.  Force-bind confirmed it:
#   echo 0-0001 > /sys/bus/i2c/drivers/i2c_hid_of/bind   ->  rc=1, ENXIO
#
# ATTEMPT 2 (RESET=1 RESET_FLAG=0, built 2026-09-13): add the shared reset GPIO so
# i2c-hid-of can drive it.
#   reset-gpios = <&pio 5 GPIO_ACTIVE_HIGH>       (flag 0, matching the vendor's
#                                                  `novatek,reset-gpio = <&pio 5 0>` and both
#                                                  panel nodes' `ctp-rst-gpios = <&pio 5 0>`)
#   The reasoning was that i2c_hid_of_power_up() drives the line to LOGICAL 0, so
#   ACTIVE_HIGH makes that a physical change from the observed idle `out hi`.  That
#   reasoning was WRONG -- see attempt 3.
#
# ATTEMPT 3 (RESET=1 RESET_FLAG=1 SUPPLY=1): two changes, both from new hardware evidence
# taken on the 2026-09-14 boot with attempt 2 in p10.
#
#  (a) THE ATTEMPT-2 RESET POLARITY IS INVERTED.  i2c-hid-of.c starts the line with
#      `devm_gpiod_get_optional(dev, "reset", GPIOD_OUT_HIGH)` -- "/* Start out with reset
#      asserted */" -- and its power_up does gpiod_set_value_cansleep(reset_gpio, 0).  Logical
#      1 therefore means ASSERTED and logical 0 means RELEASED, which is the standard
#      active-low reset convention: only with GPIO_ACTIVE_LOW does power_up drive the pin
#      physically HIGH (released).  With the attempt-2 flag 0 it drives the pin physically
#      LOW, i.e. it holds the controller IN RESET for the whole HID descriptor read, which
#      guarantees the NAK.  The vendor's own flag cell (0) is not evidence about polarity:
#      their driver pokes the raw gpio and re-asserts the correct sequence itself.
#      Corroboration: the shared-GPIO framework's resting state for gpio-5 is `out hi`, and
#      that is the state the panel driver leaves the line in while the panel is in use --
#      i.e. released.  So ACTIVE_LOW (flag 1) reproduces the vendor's operating level.
#      Side note: with ACTIVE_LOW the driver's own sequence becomes assert-at-request ->
#      power_up RELEASES the line, which is the vendor's assert/release reset pulse.
#
#  (b) THE CONTROLLER IS (almost certainly) UNPOWERED.  i2c-hid-of requests two supplies by
#      name -- "vdd" and "vddl" (i2c-hid-of.c:121-123) -- and the touch node declares
#      NEITHER, so both fall back to dummy regulators ("supply vdd not found, using dummy
#      regulator" x2 in dmesg) and nothing is ever switched on.  The panel/touch assembly's
#      1.8 V rail is pp1800: the three panel nodes carry `pp1800-supply = <&mt6359_vrf18_reg>`
#      and in the LIVE tree that resolves to phandle 0x117.  On the 2026-09-14 boot VRF18 read
#      `use 0 open 0` in /sys/kernel/debug/regulator/regulator_summary -- i.e. OFF.  The
#      vendor's touch node has no supply property either, so the vendor brings the rail up
#      from its panel driver, which does not exist in mainline yet.  Attempt 3 therefore
#      points BOTH supply names at that rail, so i2c-hid-of's own power_up enables it:
#        vdd-supply  = <&mt6359_vrf18_reg>
#        vddl-supply = <&mt6359_vrf18_reg>
#      (Both names are registered as fixups; the placeholder is resolved by the applier,
#      exactly like the pio references above, so the phandle is never hard-coded here.)
#
#   --- REQUIRED COMPANION FIX (userspace, not DT) ---------------------------------------
#   CONFIG_GPIO_SHARED_PROXY=m, and the proxy driver's id_table matches ONLY
#   "gpiolib_shared.proxy" (gpio-shared-proxy.c), while the reset special-case device that
#   gpiolib-shared.c creates is named "reset.gpio.N" (modalias auxiliary:reset.gpio) -- so
#   it can NEVER autoload.  Until the module is loaded, the touch node's reset-gpios lookup
#   returns -EPROBE_DEFER and the probe dies silently ("deferred probe pending: (reason
#   unknown)"; i2c-hid-of.c:117-119 returns PTR_ERR() bare, with no dev_err_probe, which is
#   why there is no reason string).  `modprobe gpio-shared-proxy` on the running system
#   cleared the deferral instantly.  The rootfs now writes
#   /etc/modules-load.d/gpio-shared-proxy.conf so it is loaded at every boot.
#
# WHERE THE DT LIVES IN p10
# -------------------------
#   dtbo.img (2 MiB, sha fa904a75…, sha256-verified pristine copy in docs/lab/undo-kit/)
#     header  : 32 B   magic 0xd7b7ab1e, header_size 32, entry_size 32, 4 entries,
#                      entries_offset 32, page_size 2048, version 0
#     entries : 32 B each at offset 32
#     dtbs    : contiguous from offset 160 (NO page alignment in this image):
#                 entry0 off 160     size 128,325
#                 entry1 off 128,485 size 129,221
#                 entry2 off 257,706 size 127,710   <- touch SKUs (nginx/ilitek/focaltech)
#                 entry3 off 385,416 size 127,858   <- touch SKUs (this unit uses dtbo3)
#     then    : zero padding, an AVB vbmeta blob at vbmeta_offset (~0x7e000) + 64 B footer.
#
# Entries 2 and 3 carry the same three touch SKUs, so both get the same edit; whichever one
# LK applies then has a node mainline can bind.  LK applies the overlay in preference to the
# base tree (the live DT on the device already shows this node), so nothing else changes.
#
# The AVB blob + footer are preserved byte-for-byte (only the footer's
# original_image_size is refreshed).  AVB is NOT enforced on this unit -- our own
# boot-A-patched.img carries no AVB footer at all and boots -- so this is bookkeeping.
#
# ENV
# ---
#   This builder is single-purpose: RESET=1, RESET_FLAG=1, SUPPLY=1 are FORCED
#   (attempt-3 touch baseline). Override env is refused to keep the output to the
#   one documented configuration below.
#   SRC, OUT, WORK, ENTRIES as before (OUT defaults to p10-disp.img)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DTB="$ROOT/docs/lab/dtb"

SRC="${SRC:-$ROOT/docs/lab/undo-kit/dtbo.img}"          # pristine p10
OUT="${OUT:-$DTB/work/p10-disp.img}"
WORK="${WORK:-$DTB/work}"
ENTRIES="${ENTRIES:-2 3}"
RESET="${RESET:-1}"
RESET_FLAG="${RESET_FLAG:-1}"
SUPPLY="${SUPPLY:-1}"

# Only the two documented polarity values are legal: this cell is a bitfield in DT
# (1 = GPIO_ACTIVE_LOW, 2 = GPIO_OPEN_DRAIN, 4 = GPIO_OPEN_SOURCE, ...), so anything else
# would silently change the electrical behaviour instead of the polarity we mean to test.
case "$RESET" in 1) ;; *) echo "mk-p10-disp-dt.sh is attempt-3-only: RESET must be 1, got '$RESET'" >&2; exit 1;; esac
case "$RESET_FLAG" in 1) ;; *) echo "mk-p10-disp-dt.sh is attempt-3-only: RESET_FLAG must be 1, got '$RESET_FLAG'" >&2; exit 1;; esac
case "$SUPPLY" in 1) ;; *) echo "mk-p10-disp-dt.sh is attempt-3-only: SUPPLY must be 1, got '$SUPPLY'" >&2; exit 1;; esac

[[ -f $SRC ]] || { echo "missing pristine dtbo: $SRC" >&2; exit 1; }
mkdir -p "$WORK"

python3 - "$SRC" "$OUT" "$WORK" "$RESET" "$RESET_FLAG" "$SUPPLY" $ENTRIES <<'PY'
import hashlib, pathlib, re, struct, subprocess, sys

src, out, work, add_reset, reset_flag, add_supply = sys.argv[1:7]
add_reset = add_reset == "1"
reset_flag = int(reset_flag, 0)
add_supply = add_supply == "1"
edit_entries = [int(x) for x in sys.argv[7:]]
if not edit_entries:
    sys.exit("no entries to edit")
if not add_reset and add_supply:
    sys.exit("SUPPLY=1 without reset-gpios is not a supported combination (attempt 3 needs both)")

PRISTINE_SHA = "fa904a75556964ca30628561499721ac8c83a5add453071dd9e9db7d6676ef7f"
MAGIC        = 0xd7b7ab1e
EXPECT       = [(160, 128325, 0), (128485, 129221, 1), (257706, 127710, 2), (385416, 127858, 3)]
GPU_IRQ      = 0x6          # from irq-gpios = <&pio 6 0>
IRQ_TYPE_LEVEL_LOW = 0x8
FIXUP_PATH   = "/fragment@110/__overlay__/nt36523n@1:interrupts-extended:0"
RESET_GPIO   = 0x5          # from novatek,reset-gpio = <&pio 5 0>
RESET_FIXUP  = "/fragment@110/__overlay__/nt36523n@1:reset-gpios:0"
SUPPLY_SYMBOL = "mt6359_vrf18_reg"     # pp1800-supply: phandle 0x117 in the base tree
SUPPLY_FIXUPS = ["/fragment@110/__overlay__/nt36523n@1:vdd-supply:0",
                 "/fragment@110/__overlay__/nt36523n@1:vddl-supply:0"]
NODE_RE      = re.compile(r"^([ \t]*)nt36523n@1 \{$", re.M)

# ---- display-card fragments -------------------------------------------------
# All display overrides use target-path (plain strings the applier resolves by path),
# so no new __fixups__ symbols are needed. Fragment numbers 114-117 follow the
# existing 0-113. Style mimics dtc's own decompiler output (tabs, blank line after
# the target) so round-trip diffs stay readable.
DISP_MERGE_COMPAT = '"mediatek,mt8195-disp-merge", "mediatek,mt8188-disp-merge"'
DISP_ETHDR_COMPAT = '"mediatek,mt8195-disp-ethdr", "mediatek,mt8188-disp-ethdr"'
DISP_FRAGS = [
    # (fragment number, target-path, overlay subnode or None, body lines)
    (114, "/disp_vpp_merge0@1c014000", None,
     [f"compatible = {DISP_MERGE_COMPAT};"]),
    (115, "/disp_vpp_merge5@1c110000", None,
     [f"compatible = {DISP_MERGE_COMPAT};"]),
    (116, "/disp_ethdr@1c114000", None,
     # ethdr carries power-domains = <&power-controller VDOSYS1>, but this kernel
     # never creates a vdosys1 domain (scpsys skips non-MFG subdomains), so the
     # probe dies -110 on the unresolvable supplier. mtk_ethdr_probe itself never
     # touches the power domain (iomap + optional clocks/irq/resets only), so
     # neutralize the reference with an EMPTY property: genpd_dev_pm_attach
     # (pmdomain/core.c) attaches only when the phandle count is exactly 1, and an
     # empty property counts 0 -> attach skipped, probe proceeds. (A
     # /delete-property/ directive would be the cleaner expression, but dtc
     # silently drops it when compiling a detached overlay — measured, rc=0.)
     # If the hardware needs the rail at kms time, that failure will be loud.
     [f"compatible = {DISP_ETHDR_COMPAT};",
      "power-domains;"]),
    (117, "/", "aliases",
     ['ethdr0 = "/disp_ethdr@1c114000";']),
]

raw = pathlib.Path(src).read_bytes()
problems = []

got = hashlib.sha256(raw).hexdigest()
if got != PRISTINE_SHA:
    problems.append(f"source dtbo is not pristine: sha256={got} (expected {PRISTINE_SHA})")

# ---- header + entries must be exactly where INDEX.md says they are -------------
magic, total, hsize, esize, count, eo, psize, ver = struct.unpack_from(">8I", raw, 0)
if magic != MAGIC: problems.append(f"no DTBO magic (got 0x{magic:08x})")
if hsize != 32:   problems.append(f"unexpected header_size {hsize}")
if esize != 32:   problems.append(f"unexpected entry_size {esize}")
if eo != 32:      problems.append(f"unexpected entries_offset {eo}")
if psize != 2048: problems.append(f"unexpected page_size {psize}")
if count != len(EXPECT):
    problems.append(f"expected {len(EXPECT)} DTBO entries, found {count}")

entries = []
for i in range(count):
    sz, off, idv, rev = struct.unpack_from(">4I", raw, eo + i * esize)
    entries.append(dict(size=sz, off=off, id=idv, rev=rev))
    if off < 0 or off + 8 > len(raw):
        problems.append(f"entry{i}: dtb_offset {off} lies outside the image")
    elif struct.unpack_from(">I", raw, off)[0] != 0xd00dfeed:
        problems.append(f"entry{i} at {off}: no FDT magic")
    elif off + sz > len(raw):
        problems.append(f"entry{i}: dtb size {sz} runs past the end of the image")
for i, (off, sz, idv) in enumerate(EXPECT):
    if i >= len(entries): break
    e = entries[i]
    if (e["off"], e["size"], e["id"]) != (off, sz, idv):
        problems.append(f"entry{i} layout {e['off']},{e['size']},{e['id']} != {off},{sz},{idv}")
if total != eo + count * esize + sum(e["size"] for e in entries):
    problems.append(f"table total_size {total} != 32+{esize}*{count}+sum(dtbs)")

# ---- AVB blob + footer: find them, do not clobber them ------------------------
if raw[-64:-60] != b"AVBf":
    problems.append("no AVBf footer in the last 64 bytes")
    vbmeta_off, orig_size = 0, 0
else:
    f_ver_major, f_ver_minor = struct.unpack_from(">II", raw, len(raw) - 60)
    orig_size, vbmeta_off, vbmeta_sz = struct.unpack_from(">QQQ", raw, len(raw) - 52)
    if orig_size != total:
        problems.append(f"AVB footer original_image_size {orig_size} != table total {total}")
    if not (total <= vbmeta_off < len(raw)):
        problems.append(f"AVB vbmeta_offset {vbmeta_off} out of range for total {total}")
    else:
        for i in range(vbmeta_off, len(raw)):
            if raw[i]: break
        else:
            problems.append("vbmeta blob region is all zero -- layout misunderstood")

if problems:
    print("FATAL: refusing to build from an unexpected source image:")
    for p in problems: print("   ", p)
    sys.exit(1)

footer_start = len(raw) - 64

def decompile(blob, stem):
    p = pathlib.Path(work) / (stem + ".dtb")
    o = pathlib.Path(work) / (stem + ".dts")
    p.write_bytes(blob)
    r = subprocess.run(["dtc", "-I", "dtb", "-O", "dts", "-o", str(o), str(p)],
                       capture_output=True, text=True)
    if r.returncode != 0:
        print("FATAL: dtc -O dts failed:"); print(r.stderr[-2000:]); sys.exit(1)
    return o.read_text()

def compile_dts(text, stem):
    i = pathlib.Path(work) / (stem + ".dts")
    o = pathlib.Path(work) / (stem + ".dtb")
    i.write_text(text)
    r = subprocess.run(["dtc", "-I", "dts", "-O", "dtb", "-o", str(o), str(i)],
                       capture_output=True, text=True)
    errs = [l for l in r.stderr.splitlines() if "Error" in l]
    if r.returncode != 0 or errs:
        print("FATAL: dtc -O dtb failed:"); print("\n".join(errs) or r.stderr[-2000:]); sys.exit(1)
    return o.read_bytes()

def warnings_of(text, stem):
    """dtc warning MESSAGES only (strip the file:line.col-col prefix, which moves around
    whenever a line is inserted)."""
    i = pathlib.Path(work) / (stem + ".dts")
    i.write_text(text)
    r = subprocess.run(["dtc", "-I", "dts", "-O", "dtb", "-o", str(pathlib.Path(work) / (stem + ".dtb")),
                        str(i)], capture_output=True, text=True)
    out = set()
    for l in r.stderr.splitlines():
        k = l.find("Warning")
        if k != -1:
            out.add(l[k:].strip())
    return out

def append_fixup(text, symbol, paths, idx):
    """Append property paths to __fixups__:<symbol>'s list.  Fails loudly if the symbol's
    line is not there exactly once.  Never invents a new fixups entry: a reference the
    applier cannot resolve stays as the raw 0xFFFFFFFF placeholder (see the note in
    edit_overlay), so registering paths against a symbol that does not exist in the base
    tree would ship a broken property rather than fail."""
    fx = re.search(r"__fixups__ \{", text)
    if not fx:
        raise LookupError(f"entry{idx}: no __fixups__ node")
    lines = text[fx.end():].splitlines(keepends=True)
    pat = re.compile(r"^[ \t]*" + re.escape(symbol) + r" = ")
    hits = [k for k, l in enumerate(lines) if pat.match(l)]
    if len(hits) != 1:
        raise LookupError(f"entry{idx}: {len(hits)} '{symbol} = ' properties in __fixups__, expected 1")
    k = hits[0]
    stripped = lines[k].rstrip("\n")
    if not stripped.endswith('";'):
        raise LookupError(f"entry{idx}: {symbol} fixup list does not end with '\";'")
    lines[k] = (stripped[:-1] + "".join(f', "{p}"' for p in paths) + ";\n")
    return text[:fx.end()] + "".join(lines)

def edit_overlay(text, idx, add_reset=add_reset):
    """Apply the documented changes.  Fails loudly on any surprise."""
    probs = []
    n = len(NODE_RE.findall(text))
    if n != 1:
        probs.append(f"entry{idx}: found {n} 'nt36523n@1' node headers, expected exactly 1")

    # (1) compatible
    old_c = 'compatible = "i2c-hid-of-nvt-ts";'
    new_c = 'compatible = "hid-over-i2c";'
    if text.count(old_c) != 1:
        probs.append(f"entry{idx}: {text.count(old_c)} occurrences of {old_c}, expected 1")
    if new_c in text:
        probs.append(f"entry{idx}: already patched ({new_c} present)")
    if not probs:
        text = text.replace(old_c, new_c)

    # (2) new properties inside the touch node.
    #   The values are written as the OVERLAY PHANDLE PLACEHOLDER 0xFFFFFFFF, not as `&pio`
    #   / `&mt6359_vrf18_reg`.  MEASURED dtc behaviour (harness control D5b re-derives both
    #   halves on every run): a `&symbol` this standalone overlay cannot resolve is a hard
    #   error without -f (rc=2, no output at all), and with -f it is emitted verbatim as the
    #   raw 0xFFFFFFFF with NO __fixups__ entry -- an unresolvable placeholder that reaches
    #   the applier.  (The 2026-09-13 session recorded the property vanishing from the LIVE
    #   tree and attributed it to a silent dtc drop; the compile-time mechanism above is what
    #   this tree actually does, and it is just as fatal.)  Writing the numeric placeholder
    #   round-trips intact, and step 3 registers the __fixups__ entry the applier needs in
    #   order to substitute the real phandle.  dtc re-emits the cells padded (0x6 -> 0x06),
    #   which is why the anchor below tolerates 0x0+.
    m = NODE_RE.search(text)
    if m:
        start = m.start()
        end = text.find("\n" + m.group(1) + "};", start)
        if end == -1:
            probs.append(f"entry{idx}: could not find the end of the touch node")
        else:
            ind = m.group(1)
            prop_ind = ind + "\t"
            block = text[start:end]
            if "interrupts-extended" in block:
                probs.append(f"entry{idx}: node already has interrupts-extended")
            if add_reset and "reset-gpios" in block:
                probs.append(f"entry{idx}: node already has reset-gpios")
            if add_supply and ("vdd-supply" in block or "vddl-supply" in block):
                probs.append(f"entry{idx}: node already has vdd/vddl-supply")
            m2 = re.search(rf"^{re.escape(prop_ind)}hid-descr-addr = <0x0+>;$", block, re.M)
            if not m2:
                probs.append(f"entry{idx}: no 'hid-descr-addr' line to anchor the insert")
            else:
                add = ""
                if add_reset:
                    add += (f"\n{prop_ind}reset-gpios = <0xFFFFFFFF "
                            f"0x{RESET_GPIO:02x} 0x{reset_flag:02x}>;")
                if add_supply:
                    add += (f"\n{prop_ind}vdd-supply = <0xFFFFFFFF>;"
                            f"\n{prop_ind}vddl-supply = <0xFFFFFFFF>;")
                block_new = (block[:m2.end()]
                             + f"\n{prop_ind}interrupts-extended = <0xFFFFFFFF "
                               f"0x{GPU_IRQ:02x} 0x{IRQ_TYPE_LEVEL_LOW:02x}>;"
                             + add
                             + block[m2.end():])
                text = text[:start] + block_new + text[end:]

    # (3) register the new external phandle references in __fixups__
    pio_paths = [FIXUP_PATH] + ([RESET_FIXUP] if add_reset else [])
    for p in pio_paths:
        if p in text:
            probs.append(f"entry{idx}: {p} already in a fixup list")
    if add_supply:
        for p in SUPPLY_FIXUPS:
            if p in text:
                probs.append(f"entry{idx}: {p} already in a fixup list")
    if "/fragment@110/__overlay__/nt36523n@1" not in text:
        probs.append(f"entry{idx}: fragment@110/__overlay__/nt36523n@1 not present -- wrong fixup path")
    if probs:
        print("FATAL: refusing to patch -- the overlay is not the shape this builder expects:")
        for p in probs: print("   ", p)
        sys.exit(1)
    try:
        text = append_fixup(text, "pio", pio_paths, idx)
        if add_supply:
            text = append_fixup(text, SUPPLY_SYMBOL, SUPPLY_FIXUPS, idx)
    except LookupError as e:
        print(f"FATAL: {e}")
        sys.exit(1)
    return text

def edit_disp(text, idx):
    """Append the display-card fragments (114-117). Fails loudly on any surprise."""
    probs = []
    for frag, path, subnode, _body in DISP_FRAGS:
        if re.search(rf"^([ \t]*)fragment@{frag} \{{$", text, re.M):
            probs.append(f"entry{idx}: fragment@{frag} already exists")
    for _frag, path, subnode, _body in DISP_FRAGS:
        if subnode is None and f'target-path = "{path}"' in text:
            probs.append(f"entry{idx}: target-path {path} already overridden")
    if "ethdr0 = " in text:
        probs.append(f"entry{idx}: ethdr0 alias already present")
    if "mt8195-disp-merge" in text or "mt8195-disp-ethdr" in text:
        probs.append(f"entry{idx}: mt8195 display compatible already present")
    anchor = re.search(r"^\t__symbols__ \{$", text, re.M)
    if not anchor:
        probs.append(f"entry{idx}: no root-level __symbols__ block to anchor the insert")
    if probs:
        print("FATAL: refusing to patch display fragments -- the overlay is not the shape this builder expects:")
        for p in probs: print("   ", p)
        sys.exit(1)
    blocks = []
    for frag, path, subnode, body in DISP_FRAGS:
        if subnode is None:
            inner = "\n".join([f"\t\t__overlay__ {{", ""] +
                              [f"\t\t\t{l}" for l in body] + [f"\t\t}};"])
        else:
            inner = "\n".join([f"\t\t__overlay__ {{", ""] +
                              [f"\t\t\t{subnode} {{"] +
                              [f"\t\t\t\t{l}" for l in body] +
                              [f"\t\t\t}};", f"\t\t}};"])
        blocks.append(f"\tfragment@{frag} {{\n\t\ttarget-path = \"{path}\";\n\n{inner}\n\t}};")
    text = text[:anchor.start()] + "\n".join(blocks) + "\n\n" + text[anchor.start():]
    return text

def norm(s):
    """dtc pads hex cells (0x6 -> 0x06) and lowercases: normalise before comparing."""
    return re.sub(r"0x0*([0-9a-f])", r"0x\1", s).lower()

def norm_node(node):
    """Collapse dtc's fixup-backed cell rendering back to the placeholder form we wrote:
    `interrupts-extended = <&pio>, <0x6 0x8>` -> `<0xffffffff 0x6 0x8>`."""
    s = norm(node)
    s = s.replace("<&pio>, <", "<0xffffffff ")
    s = s.replace(f"<&{SUPPLY_SYMBOL}>, <", "<0xffffffff ")
    s = s.replace(f"<&{SUPPLY_SYMBOL}>", "<0xffffffff>")
    return s

def check_node(dts, idx, blob=None):
    """The compiled blob must actually carry every change."""
    i = dts.find("nt36523n@1 {")
    node = dts[i:dts.find("};", i)] if i != -1 else ""
    nnode = norm_node(node)
    need = ['compatible = "hid-over-i2c"',
            f'interrupts-extended = <0xffffffff 0x{GPU_IRQ:x} 0x{IRQ_TYPE_LEVEL_LOW:x}>',
            'hid-descr-addr = <0x0>']
    if add_reset:
        need.append(f'reset-gpios = <0xffffffff 0x{RESET_GPIO:x} 0x{reset_flag:x}>')
    if add_supply:
        need += ['vdd-supply = <0xffffffff>', 'vddl-supply = <0xffffffff>']
    for n in need:
        if norm(n) not in nnode:
            print(f"FATAL: entry{idx}: compiled node is missing {n!r}"); print(node); sys.exit(1)
    if "i2c-hid-of-nvt-ts" in node:
        print(f"FATAL: entry{idx}: vendor compatible survived"); print(node); sys.exit(1)
    fx = dts[dts.find("__fixups__ {"):]
    if FIXUP_PATH not in fx:
        print(f"FATAL: entry{idx}: fixup for the new property is missing"); sys.exit(1)
    if add_reset and RESET_FIXUP not in fx:
        print(f"FATAL: entry{idx}: fixup for reset-gpios is missing"); sys.exit(1)
    if add_supply:
        for p in SUPPLY_FIXUPS:
            if p not in fx:
                print(f"FATAL: entry{idx}: fixup {p} is missing"); sys.exit(1)
    if f"__overlay__/nt36523n@1:irq-gpios:0" not in fx:
        print(f"FATAL: entry{idx}: pre-existing fixups were lost"); sys.exit(1)
    if blob is not None:
        wants = [bytes.fromhex(f"ffffffff{GPU_IRQ:08x}{IRQ_TYPE_LEVEL_LOW:08x}")]
        if add_reset:
            wants.append(bytes.fromhex(f"ffffffff{RESET_GPIO:08x}{reset_flag:08x}"))
        if add_supply:
            wants.append(bytes.fromhex("ffffffff"))
        for want in wants:
            if want not in blob:
                print(f"FATAL: entry{idx}: property payload {want.hex()} not in the compiled blob")
                sys.exit(1)

def check_disp(dts, idx, blob=None):
    """The display fragments must survive the compile round-trip intact, and must
    not register any new __fixups__ symbol (all references are target-paths)."""
    for frag, path, subnode, body in DISP_FRAGS:
        m = re.search(rf"fragment@{frag} \{{(.*?)\n\t\}};", dts, re.S)
        if not m:
            print(f"FATAL: entry{idx}: fragment@{frag} missing from the compiled tree"); sys.exit(1)
        block = m.group(0)
        if f'target-path = "{path}"' not in block:
            print(f"FATAL: entry{idx}: fragment@{frag} lost its target-path {path}"); sys.exit(1)
        for line in body:
            if line not in block:
                print(f"FATAL: entry{idx}: fragment@{frag} lost {line!r}"); sys.exit(1)
    fx = dts[dts.find("__fixups__ {"):]
    for s in ("mt8195-disp-merge", "mt8195-disp-ethdr", "ethdr0", "fragment@114",
              "fragment@115", "fragment@116", "fragment@117"):
        if s in fx:
            print(f"FATAL: entry{idx}: display string {s!r} leaked into __fixups__"); sys.exit(1)
    if blob is not None:
        for want in (b"mediatek,mt8195-disp-merge", b"mediatek,mt8195-disp-ethdr",
                     b"ethdr0", b"/disp_ethdr@1c114000"):
            if want not in blob:
                print(f"FATAL: entry{idx}: {want!r} not in the compiled blob"); sys.exit(1)

new_dtbs = {}
for i, e in enumerate(entries):
    blob = raw[e["off"]:e["off"] + e["size"]]
    if i not in edit_entries:
        new_dtbs[i] = blob
        print(f"entry{i}: kept as-is ({len(blob):,} B)")
        continue
    orig_dts = decompile(blob, f"dtbo{i}-disp-orig")
    ctrl_warn = warnings_of(orig_dts, f"dtbo{i}-ctrl")
    edited = edit_overlay(orig_dts, i)
    edited = edit_disp(edited, i)
    new = compile_dts(edited, f"dtbo{i}-disp")
    new_warn = warnings_of(edited, f"dtbo{i}-disp.warncheck")
    introduced = new_warn - ctrl_warn
    if introduced:
        print(f"FATAL: entry{i}: the edit introduced new dtc warnings:")
        for w in sorted(introduced): print("   ", w[:160])
        sys.exit(1)
    rt = decompile(new, f"dtbo{i}-disp.rt")
    check_node(rt, i, new)
    check_disp(rt, i, new)
    # the ONLY difference in the recompiled round-trip must be our intended lines:
    # every removed line must match an expected pattern, every added line too, and the
    # counts must be exactly right.  Pattern-based so a new option cannot silently widen
    # the diff (the old hard-coded counts had to be re-derived by hand every time).
    import difflib
    dl = [l for l in difflib.unified_diff(orig_dts.splitlines(), rt.splitlines(),
                                          lineterm="", n=0)
          if l.startswith(("+", "-")) and not l.startswith(("+++", "---"))
          and l not in ("+", "-")]   # bare blank-line adds carry no content
    minus = [l for l in dl if l.startswith("-")]
    plus  = [l for l in dl if l.startswith("+")]
    exp_minus = ["i2c-hid-of-nvt-ts", "pio = "]
    exp_plus  = ['hid-over-i2c', "interrupts-extended = ", FIXUP_PATH]
    if add_reset:
        exp_plus += ["reset-gpios = ", RESET_FIXUP]
    if add_supply:
        exp_minus += [SUPPLY_SYMBOL + " = "]
        exp_plus  += ["vdd-supply = ", "vddl-supply = "] + SUPPLY_FIXUPS
    # display fragments only ADD lines (target-path overrides touch nothing in the
    # overlay itself; the base nodes they retarget are not part of this dtb).
    # Whole new blocks also introduce structural lines (braces, __overlay__ headers,
    # the aliases subnode); those patterns below cover exactly that scaffolding.
    exp_plus += ["fragment@114", "fragment@115", "fragment@116", "fragment@117",
                 "mt8195-disp-merge", "mt8195-disp-ethdr",
                 'target-path = "/disp_vpp_merge0@1c014000"',
                 'target-path = "/disp_vpp_merge5@1c110000"',
                 'target-path = "/disp_ethdr@1c114000"',
                 'target-path = "/"',
                 'ethdr0 = "/disp_ethdr@1c114000"',
                 "power-domains;",
                 "__overlay__ {", "aliases {",
                 "\t\t\t};", "\t\t};", "\t};"]

    # Every removed/added line must be one of the intended changes, and every intended
    # change must be present.  Coverage-based (not line-count-based) because dtc renders a
    # whole __fixups__ list as ONE line, so a single added line can legitimately carry
    # several of the expected path strings.
    def unmatched(lines, pats):
        bad = [l for l in lines if not any(p in l for p in pats)]
        missing = [p for p in pats if not any(p in l for l in lines)]
        return bad, missing

    bad_m, miss_m = unmatched(minus, exp_minus)
    bad_p, miss_p = unmatched(plus, exp_plus)
    if len(minus) != len(exp_minus) or bad_m or miss_m or bad_p or miss_p:
        print(f"FATAL: entry{i}: tree diff is not exactly the intended change "
              f"({len(minus)} removed / {len(plus)} added, "
              f"{len(exp_minus)} / {len(exp_plus)} patterns)")
        for l in dl: print("   ", l[:160])
        for tag, v in (("unexpected removals", bad_m), ("missing removals", miss_m),
                       ("unexpected additions", bad_p), ("missing additions", miss_p)):
            if v: print(f"   {tag}: {[x[:120] for x in v]}")
        sys.exit(1)
    new_dtbs[i] = new
    print(f"entry{i}: {len(blob):,} -> {len(new):,} B ({len(new)-len(blob):+,})")

# ---- rebuild ------------------------------------------------------------------
img = bytearray(raw)
off = eo + count * esize
new_entries = []
for i in range(count):
    b = new_dtbs[i]
    new_entries.append((len(b), off, entries[i]["id"], entries[i]["rev"]))
    img[off:off + len(b)] = b
    off += len(b)
new_total = off

if new_total > vbmeta_off:
    sys.exit(f"FATAL: rebuilt DT region ({new_total:,}) would overrun the AVB blob at {vbmeta_off:,}")

# header
struct.pack_into(">8I", img, 0, MAGIC, new_total, hsize, esize, count, eo, psize, ver)
for i, (sz, o, idv, rev) in enumerate(new_entries):
    struct.pack_into(">4I", img, eo + i * esize, sz, o, idv, rev)
# zero the slack between the new DT region and the AVB blob
img[new_total:vbmeta_off] = bytes(vbmeta_off - new_total)
# AVB footer bookkeeping (original_image_size; the blob itself stays byte-identical)
struct.pack_into(">Q", img, footer_start + 12, new_total)
img = bytes(img)

# ---- verify from disk ---------------------------------------------------------
V = pathlib.Path(out); V.write_bytes(img); v = V.read_bytes()
assert len(v) == len(raw), "image size changed"
diff = {i for i, (a, b) in enumerate(zip(raw, v)) if a != b}
allowed = set(range(0, eo + count * esize))                     # header + entries
allowed |= set(range(eo + count * esize, max(new_total, total)))  # the DT region + old slack
allowed |= set(range(footer_start + 12, footer_start + 20))       # AVB footer size field
stray = diff - allowed
assert not stray, f"bytes changed outside the DT region: {sorted(stray)[:10]}"
# entries not edited must be bit-identical
for i in range(count):
    if i in edit_entries: continue
    e, (sz, o, _, _) = entries[i], new_entries[i]
    assert v[o:o + sz] == raw[e["off"]:e["off"] + e["size"]], f"entry{i} changed!"
# AVB region byte-identical apart from the footer size field
assert v[vbmeta_off:footer_start + 12] == raw[vbmeta_off:footer_start + 12], "vbmeta blob changed!"
# reload the header the loader will read
m2, t2, h2, e2, c2, o2, p2, v2 = struct.unpack_from(">8I", v, 0)
assert (m2, h2, e2, c2, o2, p2, v2) == (MAGIC, 32, 32, count, 32, 2048, ver)
assert t2 == new_total == o2 + c2 * e2 + sum(s for s, _, _, _ in new_entries)
for i, (sz, o, idv, rev) in enumerate(new_entries):
    gs, go, gi, gr = struct.unpack_from(">4I", v, eo + i * esize)
    assert (gs, go, gi, gr) == (sz, o, idv, rev)
    assert struct.unpack_from(">I", v, o)[0] == 0xd00dfeed
    assert struct.unpack_from(">I", v, o + 4)[0] == sz
assert struct.unpack_from(">Q", v, footer_start + 12)[0] == new_total

reset_txt = (f", reset-gpios (ACTIVE_{'LOW' if reset_flag else 'HIGH'})" if add_reset
             else " (no reset change)")
supply_txt = ", vdd/vddl-supply -> " + SUPPLY_SYMBOL if add_supply else ""
print()
print(f"pristine p10 : {len(raw):,} B  sha256={hashlib.sha256(raw).hexdigest()[:16]}")
print(f"  entries    : {count}   (edited: {', '.join(str(i) for i in edit_entries)})")
print(f"  changes    : touch attempt-3 (hid-over-i2c, interrupts-extended"
      + reset_txt + supply_txt + ")")
print(f"             + display: mt8195-compat on merge0/merge5/ethdr, /aliases/ethdr0")
print(f"  DT region  : {eo + count*esize:,} .. {new_total:,}   ({new_total-total:+,} B)")
print(f"  AVB blob   : preserved @ {vbmeta_off:,} (+{len(raw)-vbmeta_off:,} B tail), "
      f"footer size {orig_size:,} -> {new_total:,}")
print(f"  slack left : {vbmeta_off-new_total:,} B before the AVB blob")
print(f"new p10      : {len(v):,} B -> {out}")
print(f"  sha256     : {hashlib.sha256(v).hexdigest()}")
PY
