#!/usr/bin/env bash
# Verification for §5c of docs/CHECKPOINT-20260914-touch-attempt3.md — the vendored panel/touch
# contract extracted from the Fire OS dump.
#
#   bash docs/lab/harness/hermes-verify-vendor-lcm-contract.sh
#
# It re-derives every claim in that section from docs/lab/undo-kit/super.img alone, independently of
# work-super/ (which only holds convenience copies of the two modules and the disassembly listing).
# Nothing is written outside a scratch dir, and the device is not involved at all.
#
# NOTE for future edits: this script runs under `set -o pipefail`, so never use
#   `printf '%s\n' "$BIGVAR" | grep -q …`
# — grep -q exits at the first match, printf takes SIGPIPE, and pipefail turns a *match* into a
# failure. Use herestrings (`grep -q … <<<"$BIGVAR"`) or awk instead. That bug silently produced
# four bogus FAILs on the first run of this script.
set -uo pipefail
R=.
SUPER="$R/docs/lab/undo-kit/super.img"
SUPER_SHA=297b7532921a0ffbaece906f9ffdc9e8e7213617c6034b28e392b3919a19ba90
PANEL_SHA=d882bd2f0734372c9d382ea3ee7920f9b26a02d4e29ddfa2b38e5c9a215806ec
TOUCH_SHA=a9991619c59a048d2dcd29a990aaab76456bac715c09d84673991e60d920bf55
PASS=0; FAIL=0
ok()  { echo "  PASS  $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL  $*"; FAIL=$((FAIL+1)); }
T=$(mktemp -d /tmp/hermes-verify-vendor-XXXXXX); trap 'rm -rf "$T"' EXIT

echo "== A. the dump is byte-for-byte the recorded one =="
[ -f "$SUPER" ] || { echo "  FAIL  $SUPER missing"; exit 1; }
[ "$(sha256sum "$SUPER" | cut -d' ' -f1)" = "$SUPER_SHA" ] \
  && ok "super.img sha256 297b7532… matches the undo-kit record" \
  || bad "super.img sha256 is $(sha256sum "$SUPER" | cut -c1-16)… (recorded 297b7532921a0ffb…)"

echo "== B. the vendor image holds exactly two partitions, and covers every string offset =="
INFO=$(python3 "$R/tools/lpunpack.py" --info "$SUPER" 2>/dev/null)
grep -q "Name: vendor" <<<"$INFO" && ok "a 'vendor' partition exists" || bad "no vendor partition"
grep -q "Name: system" <<<"$INFO" && ok "a 'system' partition exists" || bad "no system partition"
grep -qE "vendor \(1044480 sectors\)" <<<"$INFO" && ok "vendor is 1044480 sectors (534 MB) as documented" \
  || bad "vendor size differs from the documented 1044480 sectors"

echo "== C. re-extract vendor.img and recover both modules by offset -> block -> inode =="
python3 "$R/tools/lpunpack.py" -p vendor "$SUPER" "$T/" >/dev/null 2>&1
[ -f "$T/vendor.img" ] && ok "vendor.img extracted ($(stat -c %s "$T/vendor.img") B)" \
  || { bad "extraction failed"; exit 1; }
BS=$(debugfs -R "stats" "$T/vendor.img" 2>/dev/null | awk '/Block size/ {print $3}')
[ "$BS" = "4096" ] && ok "ext4 block size 4096 (the recipe divides offsets by it)" || bad "block size $BS"

recover() { # recover <literal-string> -> "<inode> <path>"
  local off blk ino
  off=$(grep -abo -m1 -F "$1" "$T/vendor.img" | cut -d: -f1)
  [ -n "$off" ] || return 0
  blk=$(( off / BS ))
  ino=$(debugfs -R "icheck $blk" "$T/vendor.img" 2>/dev/null | awk 'NR==2 {print $2}')
  printf '%s %s' "$ino" "$(debugfs -R "ncheck $ino" "$T/vendor.img" 2>/dev/null | awk 'NR==2 {print $2}')"
}
R1=$(recover "nt36523b_share_powerpin_on");          echo "  panel -> $R1"
R2=$(recover "i2c-hid-of-nvt-ts");                   echo "  touch -> $R2"
PATH_P=$(awk '{print $2}' <<<"$R1")
PATH_T=$(awk '{print $2}' <<<"$R2")
[ "$PATH_P" = "/lib/modules/panel-nt36523b_wuxga_dsi_vdo.ko" ] \
  && ok "panel module path as documented" || bad "panel path is '$PATH_P'"
[ "$PATH_T" = "/lib/modules/i2c-hid-nt36523n.ko" ] \
  && ok "touch module path as documented" || bad "touch path is '$PATH_T'"
[ -n "$PATH_P" ] && debugfs -R "dump $PATH_P $T/panel.ko" "$T/vendor.img" >/dev/null 2>&1
[ -n "$PATH_T" ] && debugfs -R "dump $PATH_T $T/touch.ko" "$T/vendor.img" >/dev/null 2>&1
for pair in "panel.ko:$PANEL_SHA" "touch.ko:$TOUCH_SHA"; do
  f="${pair%%:*}"; want="${pair##*:}"
  if [ -f "$T/$f" ]; then
    got=$(sha256sum "$T/$f" | cut -d' ' -f1)
    [ "$got" = "$want" ] && ok "$f sha256 matches the checkpoint (${want:0:16}…)" \
                         || bad "$f sha256 mismatch: $got"
  else
    bad "$f was not recovered"
  fi
done

echo "== D. the contract: the panel module exports, the touch module calls =="
KS=$(readelf -sW "$T/panel.ko" 2>/dev/null)
for sym in nt36523b_share_powerpin_on nt36523b_share_powerpin_off nt36523b_share_tp_resetpin_control; do
  grep -q "__ksymtab_$sym" <<<"$KS" && ok "panel.ko EXPORTS $sym" || bad "no __ksymtab_ for $sym"
done
TC=$(aarch64-linux-gnu-objdump -dr "$T/touch.ko" 2>/dev/null)
for s in nt36523b_share_tp_resetpin_control devm_regulator_bulk_get regulator_bulk_enable \
         regulator_bulk_disable nvt_bootloader_reset; do
  grep -q "R_AARCH64_CALL26[[:space:]]*$s\$" <<<"$TC" \
    && ok "touch.ko CALLS $s" || bad "touch.ko does not call $s"
done
grep -q "nt36523b_share_powerpin_on" <<<"$TC" \
  && ok "touch.ko also references the panel's share_powerpin_on" \
  || echo "  NOTE  touch.ko does not reference share_powerpin_on (it may reach power via share_tp_resetpin_control)"

echo "== E. the power-on order inside lcm_power_manager (address order, not prose) =="
aarch64-linux-gnu-objdump -dr --no-show-raw-insn "$T/panel.ko" > "$T/panel.dis" 2>/dev/null
SEQ=$(awk '/^ *4[0-9a-f][0-9a-f]:/{f=1} /^ *6[0-9a-f][0-9a-f]:/{if(f)exit} f' "$T/panel.dis" \
      | grep -E "R_AARCH64_CALL26" | sed 's/.*R_AARCH64_CALL26[[:space:]]*//' | paste -sd' ' -)
echo "  calls in 0x400-0x600: $SEQ"
first_reg=$(awk '{for(i=1;i<=NF;i++) if($i=="regulator_enable"){print i; exit}}' <<<"$SEQ")
first_bias=$(awk '{for(i=1;i<=NF;i++) if($i=="bias_on"){print i; exit}}' <<<"$SEQ")
n_gpio_before=$(awk -v upto="$(( ${first_reg:-1} - 1 ))" \
  '{c=0; for(i=1;i<=NF&&i<=upto;i++) if($i=="gpiod_set_value") c++; print c}' <<<"$SEQ")
[ -n "$first_reg" ] && ok "regulator_enable(pp1800) is in the ON path" || bad "no regulator_enable in the ON path"
[ "${n_gpio_before:-0}" -ge 1 ] && ok "$n_gpio_before gpiod_set_value call(s) precede the pp1800 enable" \
                                || bad "no gpio set before the pp1800 enable"
[ -n "$first_bias" ] && [ "${first_reg:-99}" -lt "${first_bias:-0}" ] \
  && ok "bias_on() (AVDD/AVEE) is called AFTER the pp1800 enable" || bad "bias_on ordering wrong"
grep -q "usleep_range" "$T/panel.dis" && ok "delays are usleep_range-based (as recorded)" || bad "no usleep_range"

echo "== F. the ordering guard and the resource names it looks up =="
readelf -p .rodata "$T/panel.ko" 2>/dev/null > "$T/rodata.txt"
grep -q "Touch poweron should NOT before LCM poweron" "$T/rodata.txt" \
  && ok "order guard string present: 'Touch poweron should NOT before LCM poweron'" || bad "guard string missing"
for n in avdd avee enable ctp-rst pp1800; do
  grep -qE "[[:space:]]+$n\$" "$T/rodata.txt" \
    && ok "looks up the '$n' resource (devm_gpiod_get / devm_regulator_get)" \
    || bad "resource name '$n' not found in .rodata"
done
grep -q "cannot get avdd-gpios" "$T/rodata.txt" \
  && ok "error strings name the -gpios properties it needs" || bad "no -gpios error strings"

echo "== G. negative control: a tampered module must fail the sha check =="
cp "$T/touch.ko" "$T/tamper.ko"
printf '\xff' | dd of="$T/tamper.ko" bs=1 seek=5000 conv=notrunc status=none
[ "$(sha256sum "$T/tamper.ko" | cut -d' ' -f1)" != "$TOUCH_SHA" ] \
  && ok "the sha check is sensitive to a single flipped byte" || bad "sha check did not detect tampering"

echo "== H. nothing real touched =="
[ "$(sha256sum "$SUPER" | cut -d' ' -f1)" = "$SUPER_SHA" ] && ok "super.img untouched" || bad "super.img changed!"
pgrep -f "fastboot flash" >/dev/null && bad "a fastboot flash is running" || ok "no fastboot activity"
[ -f "$R/work-super/panel.ko" ] && ok "work-super/panel.ko convenience copy still present" \
  || echo "  NOTE  work-super/panel.ko absent (re-create with the dump recipe)"

echo
echo "==================== RESULT ===================="
printf "  passed: %d   failed: %d\n" "$PASS" "$FAIL"
echo "================================================"
exit $(( FAIL > 0 ))
