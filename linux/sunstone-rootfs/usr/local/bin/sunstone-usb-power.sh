#!/bin/bash
# sunstone-usb-power.sh - raise the RT9467 charger's USB input current limit (IAICR).
#
# Runs on both the vendor DT and our own DT. Rationale, register map and measurements:
# docs/USB-POWER.md and docs/CHECKPOINT-20260926-usb-power-15w.md. Compared with the
# first version (vendor DT only, /dev/i2c-1 hard-coded):
#   * finds the charger bus by its controller's MMIO address (11e00000.i2c, the vendor's
#     and mainline's i2c1), not by a bus number; SUNSTONE_I2C_BUS still overrides;
#   * checks the chip ID (reg 0x40 bits 4-7 == 9, RT9467) before writing anything;
#   * if a kernel driver owns 0x5b (rt9467-charger, step 2), uses its power_supply
#     input_current_limit instead of raw I2C (raw I2C_SLAVE would get EBUSY anyway);
#   * writes ONLY reg 0x03 (IAICR + ILIM_EN). Never ICHG (0x07), CV (0x04), BC1.2
#     (0x12) or anything else.
set -u

CTRL=${SUNSTONE_CHG_CTRL:-11e00000.i2c}          # platform device of the charger's I2C controller
ADDR=${SUNSTONE_CHG_ADDR:-0x5b}
LIMIT_MA=${SUNSTONE_USB_LIMIT_MA:-3000}
LOG=/var/log/sunstone-usb-power.log

log() {
	local msg="[$(date -Is)] $*"
	echo "$msg" >&2
	{ echo "$msg" >>"$LOG"; } 2>/dev/null || true
}

find_bus() {
	local a
	[ -n "${SUNSTONE_I2C_BUS:-}" ] && { echo "$SUNSTONE_I2C_BUS"; return 0; }
	for a in /sys/bus/platform/devices/"$CTRL"/i2c-[0-9]*; do
		[ -d "$a" ] && { echo "/dev/${a##*/}"; return 0; }
	done
	return 1
}

# The adapter is built in (CONFIG_I2C_MT65XX=y, CONFIG_I2C_CHARDEV=y); wait anyway so a
# slow probe never turns into a silent 500 mA session.
BUS=""
for _ in $(seq 60); do
	BUS=$(find_bus) && [ -c "$BUS" ] && break
	BUS=""
	sleep 1
done
if [ -z "$BUS" ]; then
	log "SKIP: no I2C adapter under /sys/bus/platform/devices/$CTRL (bus not enabled in this DT?)"
	exit 0
fi

# Step 2 path: a kernel driver owns the chip -> use its sysfs knob (input limit only).
nr=${BUS##*/i2c-}
client=/sys/bus/i2c/devices/$nr-$(printf '%04x' "$ADDR")
if [ -e "$client/driver" ]; then
	for psy in "$client"/power_supply/*/input_current_limit; do
		[ -w "$psy" ] || continue
		old=$(cat "$psy")
		echo $((LIMIT_MA * 1000)) >"$psy" && \
			log "input_current_limit via driver: $old -> $(cat "$psy") uA ($psy)" && exit 0
	done
	log "power limit NOT applied: $client has a driver but no writable input_current_limit"
	exit 1
fi

command -v python3 >/dev/null 2>&1 || { log "SKIP: python3 missing"; exit 0; }

out=$(python3 - "$BUS" "$ADDR" "$LIMIT_MA" 2>&1 <<'EOF'
import fcntl, os, sys

bus, addr, limit_ma = sys.argv[1], int(sys.argv[2], 0), int(sys.argv[3])
fd = os.open(bus, os.O_RDWR)
fcntl.ioctl(fd, 0x0703, addr)              # I2C_SLAVE (not FORCE: fails if a driver owns it)

def rd(reg):
    os.write(fd, bytes([reg & 0xFF]))
    return os.read(fd, 1)[0]

def wr(reg, val):
    os.write(fd, bytes([reg & 0xFF, val & 0xFF]))

vid = rd(0x40) >> 4                        # DEVICE_ID bits 4-7: 9 = RT9467, 8 = RT9466
if vid != 9:
    sys.exit("not an RT9467 at %s 0x%02x (DEVICE_ID 0x%02x); nothing written" % (bus, addr, vid))

old = rd(0x03)
n = (limit_ma - 100) // 50                 # IAICR: 100 mA + n*50 mA
if not 0 <= n <= 0x3F:
    sys.exit("IAICR out of range for %d mA" % limit_ma)
new = (n << 2) | (old & 0x02)              # keep bit1, clear ILIM_EN (bit0)
if old != new:
    wr(0x03, new)
got = rd(0x03)
if got != new:
    sys.exit("write did not stick: 0x%02x -> 0x%02x" % (old, got))
print("%s IAICR reg 0x03: 0x%02x -> 0x%02x  (limit %d mA, was %d mA)"
      % (bus, old, got, 100 + n * 50, 100 + (old >> 2 & 0x3F) * 50))
stat, statc, ichg = rd(0x42), rd(0x50), rd(0x07)
print("CHG_STAT=0x%02x (charging=%s)  CHG_STATC=0x%02x (pwr_rdy=%d mivr=%d)  ICHG reg=0x%02x (untouched)"
      % (stat, (stat >> 6) & 3, statc, statc >> 7 & 1, statc >> 6 & 1, ichg))
if not (statc >> 7 & 1):
    print("WARNING: PWR_RDY=0, no VBUS - limit is set but inactive")
EOF
)
rc=$?
if [ "$rc" -eq 0 ]; then
	log "${out}"
else
	log "power limit NOT applied (rc=$rc): ${out}"
	exit 1
fi
