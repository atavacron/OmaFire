#!/usr/bin/env bash
# install-panel-pwr.sh - make the panel-power fix (and therefore touch) survive reboot, over the
# console or over adb. No flash, no fastboot, no p20 write: everything lands on p26.
#
#   bash docs/lab/install-panel-pwr.sh                      # install (over the ttyGS0 console)
#   VIA=adb bash docs/lab/install-panel-pwr.sh              # install (over adb; use from TWRP too)
#   VIA=adb bash docs/lab/install-panel-pwr.sh --rollback    # remove everything
#
# What it installs (all idempotent):
#   /lib/modules/7.2.3-dirty/extra/panel_pwr_nt36523b.ko   the panel-power module
#   /etc/systemd/system/panel-pwr-rebind.service           loads it LATE, then re-probes 0-0001
#
# Why not /etc/modules-load.d: the first version did that. A probe-y module loaded in early boot
# can stall the whole boot before any console exists (2026-09-14: kernel A up, ttyGS0 silent). The
# module now loads from a unit with TimeoutStartSec, and this script actively removes the old conf.
set -euo pipefail
R=.
KO=$R/linux/sunstone-mods/panel_pwr_nt36523b/panel_pwr_nt36523b.ko
UNIT=$R/linux/rootfs/etc/systemd/system/panel-pwr-rebind.service
KREL=7.2.3-dirty
# ROOT: from TWRP the rootfs is mounted at /data, so use `VIA=adb ROOT=/data bash ...`.
# In the running system leave it empty and ROOT is just /.
ROOT=${ROOT:-}
EXTRA=$ROOT/lib/modules/$KREL/extra
UNIT_DST=$ROOT/etc/systemd/system/panel-pwr-rebind.service
WANTS_DST=$ROOT/etc/systemd/system/multi-user.target.wants/panel-pwr-rebind.service
STALE_CONF=$ROOT/etc/modules-load.d/panel_pwr.conf
# Boot loads the module POWER-ONLY (drm=0): the drm_panel/attach path is not safe at boot yet.
MODPROBE_CONF=$ROOT/etc/modprobe.d/panel_pwr.conf
VIA=${VIA:-acm}

if [ "$VIA" = adb ]; then
	ADB=$R/tools/platform-tools/adb
	sh_() { "$ADB" shell "$1"; }
	# adb push creates directories as needed and needs no staging
	put() { "$ADB" push "$1" "$2" >/dev/null 2>&1 && echo "   pushed $(basename "$1") -> $2"; }
else
	sh_() { python3 "$R/docs/lab/acm.py" send "$1" "${2:-8}"; }
	put() { NO_LOAD=1 REMOTE=/tmp bash "$R/docs/lab/deploy-module.sh" "$1" >/dev/null 2>&1
	        sh_ "install -m 0644 /tmp/$(basename "$1") $2" 6 >/dev/null
	        echo "   sent $(basename "$1") -> $2 (console)"; }
fi

if [ "${1:-}" = "--rollback" ]; then
	echo "== rollback (removes the module, the unit, the stale early-load conf)"
	# systemctl/depmod do not exist in TWRP (that is a normal way to run this); rm does
	sh_ "systemctl disable panel-pwr-rebind.service 2>/dev/null | tail -1; \
	     rm -f $WANTS_DST $UNIT_DST $STALE_CONF $MODPROBE_CONF $EXTRA/panel_pwr_nt36523b.ko; \
	     command -v systemctl >/dev/null && systemctl daemon-reload; \
	     command -v depmod >/dev/null && (cd /lib/modules/$KREL && depmod -a); \
	     echo ROLLBACK_DONE; ls $STALE_CONF $UNIT_DST $WANTS_DST $MODPROBE_CONF $EXTRA/panel_pwr_nt36523b.ko 2>&1 | head -5" 20
	exit 0
fi

LOCAL_SHA=$(sha256sum "$KO" | cut -d' ' -f1)
echo "== 1. module -> $EXTRA (sha256 $(cut -c1-16 <<<"$LOCAL_SHA"))"
sh_ "mkdir -p $EXTRA" 5 >/dev/null
put "$KO" "$EXTRA/panel_pwr_nt36523b.ko"
OUT=$(sh_ "sha256sum $EXTRA/panel_pwr_nt36523b.ko 2>/dev/null" 6)
grep -q "$LOCAL_SHA" <<<"$OUT" || { echo "!! module missing or wrong sha in $EXTRA:"; echo "$OUT"; exit 2; }
echo "   verified on device"
sh_ "command -v depmod >/dev/null && (cd /lib/modules/$KREL && depmod -a) && echo DEPMOD_OK" 10 | grep -q DEPMOD_OK \
	&& echo "   depmod ok" || echo "   (no depmod here - TWRP; skipped)"

echo "== 2. unit -> $UNIT_DST"
put "$UNIT" "$UNIT_DST"

echo "== 3. remove the stale early-load conf and enable the unit"
sh_ "mkdir -p \$(dirname $MODPROBE_CONF); echo options panel_pwr_nt36523b drm=0 > $MODPROBE_CONF; \
     echo \"modprobe conf: \$(tail -1 $MODPROBE_CONF)\"; \
     rm -f $STALE_CONF; \
     command -v systemctl >/dev/null && { systemctl daemon-reload; systemctl enable --now panel-pwr-rebind.service >/dev/null 2>&1; } || { mkdir -p \$(dirname $WANTS_DST); ln -sf /etc/systemd/system/panel-pwr-rebind.service $WANTS_DST; echo \"enable: symlink created by hand (no systemctl here)\"; }; \
     echo \"stale conf: \$(ls $STALE_CONF 2>/dev/null || echo removed)\"; \
     echo \"unit enabled: \$(readlink $WANTS_DST 2>/dev/null || echo MISSING)\"" 20

echo "== 4. state"
sh_ "echo \"module: \$(lsmod | grep -c panel_pwr_nt36523b)\"; \
     echo \"panel gpio25: \$(grep -E 'gpio-25 ' /sys/kernel/debug/gpio 2>/dev/null)\"; \
     echo \"ctp nodes: \$(grep '^N: Name' /proc/bus/input/devices 2>/dev/null | grep -c 0603)\"" 12
