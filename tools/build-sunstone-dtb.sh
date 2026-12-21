#!/bin/bash
# build-sunstone-dtb.sh - our board DT -> a p22 (vendor_boot) image. Host only; never flashes.
#
#   tools/build-sunstone-dtb.sh [OUT_DIR]
#
# 1. cpp + dtc the board file against the kernel tree (without -@: tools/add-dtbo-sink.py
#    writes __symbols__ itself);
# 2. add the sink for the vendor dtbo's labels;
# 3. pack it into the pristine p22 with our cmdline. mk-vendor-boot.py runs
#    tools/lk-dt-check.py against the dtbo in p10 and writes nothing if LK would hang.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KSRC="${KSRC:-$ROOT/linux/upstream}"                 # Linux source tree (gitignore'd, see README)
[[ -d $KSRC ]] || { echo "kernel tree not found: $KSRC (set KSRC=/path/to/linux-7.2.3)" >&2; exit 1; }
DTS="$ROOT/linux/arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dts"
DTBO="${DTBO:-$ROOT/docs/lab/dtb/work/p10-touch3.img}"   # what p10 holds
OUT="${1:-$ROOT/linux/dtb-out}"

[[ -e $DTBO ]] || {
	echo "DTBO image not found: $DTBO" >&2
	echo "  It is a device artefact (the tablet's dtbo partition, p10), not committed." >&2
	echo "  Fetch it from your unlocked tablet in kaeru fastboot: fastboot fetch dtbo dtbo.img" >&2
	echo "  Then run: DTBO=/path/to/dtbo.img tools/build-sunstone-dtb.sh" >&2
	exit 1
}

# Stock vendor_boot cmdline plus: keep everything LK left on (clocks, power domains,
# regulators) until each owner is described, and a ramoops buffer in LK's pstore region so
# a failed boot leaves its log. bootopt= tells LK the kernel is 64-bit.
CMDLINE="${CMDLINE:-bootopt=64S3,32N2,64N2 buildvariant=user clk_ignore_unused pd_ignore_unused regulator_ignore_unused ramoops.mem_address=0x5ec10000 ramoops.mem_size=0xe0000 ramoops.record_size=0x20000 ramoops.console_size=0x40000 ramoops.pmsg_size=0 ramoops.ftrace_size=0 ramoops.ecc=0}"

mkdir -p "$OUT"
cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
    -I "$KSRC/include" -I "$KSRC/arch/arm64/boot/dts/mediatek" -I "$KSRC/scripts/dtc/include-prefixes" \
    "$DTS" -o "$OUT/sunstone.pp.dts"
dtc -q -I dts -O dtb -o "$OUT/sunstone-nosink.dtb" "$OUT/sunstone.pp.dts"
python3 "$ROOT/tools/add-dtbo-sink.py" "$OUT/sunstone-nosink.dtb" "$DTBO" "$OUT/sunstone.dtb"
# Packing a p22 (vendor_boot) is optional: boot.img v2 carries its own DTB, and the
# pristine vendor_boot (a device artefact) is not in a fresh clone. Pack only if present.
if [[ -f "$ROOT/docs/lab/undo-kit/vendor_boot.img" ]]; then
	python3 "$ROOT/tools/mk-vendor-boot.py" --dtb "$OUT/sunstone.dtb" --dtbo "$DTBO" \
	    --cmdline "$CMDLINE" --out "$OUT/p22-sunstone.img"
	if [[ -x "$ROOT/tools/ufdt-build/ufdt_apply" && -f "$ROOT/docs/lab/dtb/vendor_boot-fdt0-off3dd040.dtb" ]]; then
		python3 "$ROOT/tools/lk-dt-check.py" --vendor-boot "$OUT/p22-sunstone.img" --dtbo "$DTBO" \
		    --out "$OUT/kernel-view.dtb" > /dev/null
		dtc -q -I dtb -O dts -s -o "$OUT/kernel-view.dts" "$OUT/kernel-view.dtb"
		echo "kernel's view (before LK's own fixups): $OUT/kernel-view.dts"
	else
		echo "note: LK DT check skipped (needs tools/ufdt-build/ufdt_apply and lk_main_dtb; optional)"
	fi
else
	echo "note: p22 pack skipped (docs/lab/undo-kit/vendor_boot.img is a device artefact, not in the repo)"
fi
echo "wrote $OUT/sunstone.dtb"
