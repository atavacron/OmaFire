#!/usr/bin/env bash
# Ad-hoc verification for docs/lab/flash-A-hybrid.sh after the step-6 timing fix.
# Retained deliberately so the evidence is reproducible: bash /tmp/hermes-verify-handoff.sh
#
# Real defect being guarded: step 6 proved the handoff by asking the console for `df` on a
# short retry loop. The Arch rootfs's serial getty does not appear until ~2-3 min after the
# handoff, so several genuinely-successful boots were reported rc=4. Step 6 now waits
# HANDSHAKE_WAIT seconds (default 300).
#
# Drives the REAL script end-to-end inside a throwaway fake ROOT whose fastboot, lsusb and
# acm.py are stubs. Fully hermetic — the tablet cannot be touched.
set -uo pipefail
R=.
SRC="$R/docs/lab/flash-A-hybrid.sh"
PASS=0; FAIL=0
ok()  { echo "  PASS  $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL  $*"; FAIL=$((FAIL+1)); }
TMP=$(mktemp -d /tmp/hermes-verify-XXXXXX); trap 'rm -rf "$TMP"' EXIT

echo "== A. syntax + structure =="
bash -n "$SRC" && ok "bash -n flash-A-hybrid.sh" || bad "syntax"
grep -q 'for p in mmcblk0p26 mmcblk0p24' "$SRC" && ok "accepts p26 first, p24 as fallback" || bad "accept list missing"
grep -q 'HANDSHAKE_WAIT="${HANDSHAKE_WAIT:-300}"' "$SRC" && ok "waits 300s by default, overridable" || bad "no configurable wait"
grep -q 'while (( i \* 20 < HANDSHAKE_WAIT ))' "$SRC" && ok "polls on a time budget, not a fixed count" || bad "still a short fixed loop"

# $1=case name  $2=HANDSHAKE_WAIT  $3=df line  $4=silent polls before answering
# echoes "<rc> <logpath>"
run_case() {
  local name="$1" wait="$2" dfline="$3" silent="$4"
  local root="$TMP/$name"
  mkdir -p "$root/tools/platform-tools" "$root/aa/bb" "$root/docs/lab" "$root/bin" "$root/linux"
  cp "$SRC" "$root/aa/bb/f.sh"; : > "$root/linux/boot-A-hybrid.img"
  cat > "$root/tools/platform-tools/fastboot" <<'FB'
#!/bin/sh
case "$1" in
  devices) echo "FAKE1234	fastboot";;
  getvar)  echo "product: sunstone";;
  flash)   echo "Sending 'boot' (14692 KB)  OKAY [ 0.361s]"; echo "Writing 'boot'  OKAY";;
  reboot)  echo "Rebooting  OKAY";;
esac
exit 0
FB
  chmod +x "$root/tools/platform-tools/fastboot"
  printf '#!/bin/sh\necho "Bus 003 Device 125: ID 0525:a4a7 Netchip Technology, Inc."\n' > "$root/bin/lsusb"
  chmod +x "$root/bin/lsusb"
  # acm.py stub: 'read' emits the handoff banner; 'send' stays SILENT for the first $4 polls
  # (that is the real-world case: rootfs getty not up yet), then answers with the df line.
  cat > "$root/docs/lab/acm.py" <<PY
import os, sys
mode = sys.argv[1] if len(sys.argv) > 1 else ""
if mode == "read":
    print("sunstone: found rootfs on /dev/mmcblk0p26")
    print("sunstone: handing off - switch_root /newroot /sbin/init")
elif mode == "send":
    st = os.path.join("$root", "polls")
    n = int(open(st).read() or 0) if os.path.exists(st) else 0
    open(st, "w").write(str(n + 1))
    if n >= $4:
        print("Filesystem           1K-blocks      Used Available Use% Mounted on")
        print("$3")
    else:
        print("(no output)")
PY
  STUB=1 PATH="$root/bin:$PATH" HANDSHAKE_WAIT="$wait" WAIT_SECS=5 bash "$root/aa/bb/f.sh" >/dev/null 2>&1
  echo "$? $(ls -t "$root"/docs/lab/flash-A-hybrid-*.log 2>/dev/null | head -1)"
}
split_out() { RC="${1%% *}"; LOGF="${1#* }"; }

echo "== B. p26 answered at once -> rc=0 =="
split_out "$(run_case p26 1 "/dev/mmcblk0p26 55329448 10036612 42482252 20% /" 0)"
[ "$RC" = "0" ] && ok "rc=0" || bad "rc=$RC (expected 0)"
grep -q "CONFIRMED: console shell reports /dev/mmcblk0p26" "$LOGF" 2>/dev/null && ok "reports p26" || bad "no p26 line"
grep -q "handoff to /dev/mmcblk0p26 works end to end" "$LOGF" 2>/dev/null && ok "summary names p26" || bad "summary wrong"

echo "== C. SLOW console (silent 2 polls) -> still rc=0  [the bug that caused rc=4] =="
split_out "$(run_case slow 90 "/dev/mmcblk0p26 55329448 10036612 42482252 20% /" 2)"
[ "$RC" = "0" ] && ok "rc=0 despite a late-answering console" || bad "rc=$RC (expected 0)"
grep -q "CONFIRMED: console shell reports /dev/mmcblk0p26" "$LOGF" 2>/dev/null && ok "eventually confirms p26" || bad "never confirmed"
grep -q "still waiting for the rootfs console" "$LOGF" 2>/dev/null && ok "logs that it is waiting" || bad "no progress logging"

echo "== D. p24 still works (pilot must not regress) =="
split_out "$(run_case p24 1 "/dev/mmcblk0p24 544256 2008 514600 0% /" 0)"
[ "$RC" = "0" ] && ok "rc=0" || bad "rc=$RC (expected 0)"
grep -q "CONFIRMED: console shell reports /dev/mmcblk0p24" "$LOGF" 2>/dev/null && ok "reports p24" || bad "no p24 line"

echo "== E. negative: banner says p26 but df shows p20 -> rc=4 (no false pass) =="
split_out "$(run_case falsepass 1 "/dev/mmcblk0p20 16384 1 16383 1% /boot" 0)"
[ "$RC" = "4" ] && ok "rc=4" || bad "rc=$RC (expected 4)"
grep -q "rootfs console never answered within 1s" "$LOGF" 2>/dev/null && ok "names the real reason" || bad "unclear error"

echo "== F. no handoff banner -> rc=3 (unchanged path) =="
root="$TMP/noho"; mkdir -p "$root/tools/platform-tools" "$root/aa/bb" "$root/docs/lab" "$root/bin" "$root/linux"
cp "$SRC" "$root/aa/bb/f.sh"; : > "$root/linux/boot-A-hybrid.img"
cp "$TMP/p26/tools/platform-tools/fastboot" "$root/tools/platform-tools/fastboot"
cp "$TMP/p26/bin/lsusb" "$root/bin/lsusb"
printf 'import sys\nprint("nothing relevant")\n' > "$root/docs/lab/acm.py"
PATH="$root/bin:$PATH" HANDSHAKE_WAIT=1 WAIT_SECS=5 bash "$root/aa/bb/f.sh" >/dev/null 2>&1; rc=$?
[ "$rc" = "3" ] && ok "rc=3 when the handoff banner never appears" || bad "rc=$rc (expected 3)"

echo "== G. nothing real was touched =="
pgrep -af "flash-A-hybrid" | grep -v pgrep | grep -v "bash -c" | grep -qv "$TMP" \
  && bad "a real flash script is running" || ok "no real flash script ran"
printf "  info  flash-A-hybrid.sh sha256: %s\n" "$(sha256sum "$SRC" | cut -c1-16)"
printf "  info  boot-A-drm.img sha256:    %s\n" "$(sha256sum "$R/linux/boot-A-drm.img" | cut -c1-16)"
echo
echo "==================== RESULT ===================="
printf "  passed: %d   failed: %d\n" "$PASS" "$FAIL"
echo "================================================"
exit $(( FAIL > 0 ))
