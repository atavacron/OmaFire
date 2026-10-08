#!/usr/bin/env bash
# Ad-hoc verification for the sunstone GPU-up change set (2026-09-22).
# NOT a test suite: rebuild + artifact checks on the host, live GLES2
# smoke on the tablet when the console is present. Exit 0 = all PASS.
set -uo pipefail
R=.
M1=$R/linux/sunstone-mods/panfrost_sunstone
M2=$R/linux/sunstone-mods/sunstone_gpu_fix
fails=0

chk() { # chk <name> <cmd...>
	local name="$1"; shift
	if "$@" >/dev/null 2>&1; then
		echo "PASS $name"
	else
		echo "FAIL $name"; fails=$((fails + 1))
	fi
}

has() { # has <name> <file> <fixed-string>   (no pipes -> no SIGPIPE trap)
	local name="$1" out
	out=$(grep -c -F -m1 -- "$3" "$2" 2>/dev/null) || out=0
	if [ "${out:-0}" -ge 1 ]; then
		echo "PASS $name"
	else
		echo "FAIL $name"; fails=$((fails + 1))
	fi
}

# 1. Fresh compile of exactly the changed translation units
touch "$M1/panfrost_device.c" "$M1/panfrost_devfreq.c" "$M1/panfrost_drv.c" \
      "$M2/sunstone_gpu_fix.c"
unset PYTHONPATH
chk "rebuild panfrost_sunstone" \
	make -C "$R/linux/build" M="$M1" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
chk "rebuild sunstone_gpu_fix" \
	make -C "$R/linux/build" M="$M2" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
chk "panfrost_sunstone.ko exists" test -s "$M1/panfrost_sunstone.ko"
chk "sunstone_gpu_fix.ko exists"  test -s "$M2/sunstone_gpu_fix.ko"

# 2. The changed behaviours are present in the built objects / sources
has "shim: optional clock"            "$M1/panfrost_device.c" "devm_clk_get_optional"
has "shim: link-add non-fatal"        "$M1/panfrost_device.c" "genpd core owns it"
has "shim: devfreq skip guard"        "$M1/panfrost_devfreq.c" "!pfdev->comp->num_supplies"
has "shim: ged supply disabled"       "$M1/panfrost_drv.c" ".num_supplies = 0,"
has "shim: 3 pm domains (core0-2)"    "$M1/panfrost_drv.c" ".num_pm_domains = 3,"
has "ko: non-fatal link string"       "$M1/panfrost_sunstone.ko" "adding device link failed (genpd core owns it)"
has "overlay ko: fdt blob embedded"   "$M2/sunstone_gpu_fix.ko" "sunstone_gpu_fix"

# 3. Overlay dtbo: regenerate deterministically and check contents
chk "dtc regenerates dtbo" \
	dtc -I dts -O dtb -o /tmp/hermes-verify-gpu-fix.dtbo "$M2/sunstone_gpu_fix.dts"
chk "dtbo byte-identical to shipped" \
	cmp /tmp/hermes-verify-gpu-fix.dtbo "$M2/sunstone_gpu_fix.dtbo"
dts_out=$(dtc -I dtb -O dts "$M2/sunstone_gpu_fix.dtbo" 2>/dev/null)
for needle in 'target-path = "/mali@13000000"' 'power-domain-names = "core0"' \
	      'clocks = <0xc8 0x00>' 'interrupt-names = "gpu"' \
	      'power-domains = <0x44 0x02 0x44 0x03 0x44 0x04>'; do
	case "$dts_out" in
		*"$needle"*) echo "PASS overlay has $needle" ;;
		*)           echo "FAIL overlay has $needle"; fails=$((fails + 1)) ;;
	esac
done

# 4. gles_smoke.c sanity (compile happens on the device; host has no GLES headers)
has "gles_smoke: readback assertion" "$R/docs/lab/work/gles_smoke.c" "GLES2_SMOKE: PASS"
has "gles_smoke: EGL_VENDOR fix"     "$R/docs/lab/work/gles_smoke.c" "eglQueryString(dpy, EGL_VENDOR)"

# 5. Live device run (only when the tablet console is up)
if [ -c "${ACM_DEV:-/dev/null}" ]; then
	export ACM_DEV
	out=$(NO_LOAD=1 REMOTE=/tmp bash "$R/docs/lab/deploy-module.sh" \
		"$R/docs/lab/work/gles_smoke.c" 2>&1)
	case "$out" in
		*"sha256 verified on the device"*) echo "PASS device transfer+sha" ;;
		*) echo "FAIL device transfer+sha"; fails=$((fails + 1)) ;;
	esac
	run=$(python3 "$R/docs/lab/acm.py" send \
		'gcc -O2 -o /tmp/gles_smoke /tmp/gles_smoke.c -lEGL -lGLESv2 -lgbm && /tmp/gles_smoke; echo TEST_RC:$?' 90 2>&1)
	case "$run" in
		*"GLES2_SMOKE: PASS"*) echo "PASS device GLES2 smoke (Mali-G57 panfrost render)" ;;
		*) echo "FAIL device GLES2 smoke"; echo "$run" | tail -5; fails=$((fails + 1)) ;;
	esac
	case "$run" in
		*"TEST_RC:0"*) echo "PASS device smoke rc=0" ;;
		*) echo "FAIL device smoke rc"; fails=$((fails + 1)) ;;
	esac
	python3 "$R/docs/lab/acm.py" send 'rm -f /tmp/gles_smoke /tmp/gles_smoke.c' 3 >/dev/null 2>&1
else
	echo "SKIP device run (no tablet console at ${ACM_DEV:-unset})"
fi

rm -f /tmp/hermes-verify-gpu-fix.dtbo
echo "== done: $fails failure(s) =="
exit $((fails > 0))
