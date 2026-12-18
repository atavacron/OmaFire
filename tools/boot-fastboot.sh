#!/usr/bin/env bash
# boot-fastboot.sh - put the tablet into kaeru fastboot from a running system.
#
#   tools/boot-fastboot.sh [--serial PORT] [--no-reboot]
#
# WHY THIS EXISTS. On this unit the volume keys do NOT enter fastboot: Volume
# Down + Power from off boots the RECOVERY partition (TWRP), whose splash says
# "RECOVERY" and which, when its root is missing, drops to a BusyBox shell
# whose init is called "grok-init" (2026-12-18, three attempts). LK reads the
# rocker as a recovery request. The reliable entry is the preloader's own
# factory command: a reboot passes through the MediaTek preloader, which
# enumerates as 0E8D:2000 for about two seconds; sending it the 8 bytes
# FACTFACT in that window makes it jump to fastboot instead of LK.
#
# This is the amonet-sunstone "boot-fastboot" step (modules/handshake2.py
# FACTFACT, MIT) reduced to what the entry needs, so the repo carries it: the
# amonet tree under tools/ is gitignored and a fresh clone had no way in.
# No exploit, no payload, nothing is written to any partition.
#
# The handshake must be ARMED BEFORE the reboot: the preloader window is
# ~2 s end to end and the handshake itself lands in ~60 ms once the port
# appears. Measured 2026-12-18: port 09:33:59.506, FACTFACT 09:33:59.565,
# kaeru (1949:06b0) on the bus by 09:34:03.
#
# Requirements: python3 with pyserial (the only non-stdlib import), and the
# tablet's serial console (/dev/ttyACM0, the 0525:a4a7 mtu3 gadget) if the
# reboot is to be issued from here. Open that port ONCE and close it once:
# per-command open/close churn wedges the mtu3 ACM gadget.
#
# Needs a running system with a shell on that console (Omarchy, or the TWRP
# shell). For a tablet that is off or in Fire OS, use adb: `adb reboot recovery`
# passes the same preloader window (lab-log section 30) with the handshake armed.
set -euo pipefail

PORT=""
REBOOT=1
while (($#)); do
	case $1 in
		--serial) PORT=${2:?--serial needs a device}; shift 2 ;;
		--no-reboot) REBOOT=0; shift ;;
		*) echo "usage: $0 [--serial /dev/ttyACM0] [--no-reboot]" >&2; exit 2 ;;
	esac
done
# /dev/ttyACM0 is a character device (NOT -f); use -e. Without it, REBOOT stays 0
# and the script only arms the handshake, waiting for a reboot that never comes.
[[ -e /dev/ttyACM0 ]] || REBOOT=0
command -v python3 >/dev/null || { echo "python3 not found" >&2; exit 1; }
python3 -c 'import serial' 2>/dev/null || { echo "python-pyserial not installed (pacman -S python-pyserial)" >&2; exit 1; }

# The handshake, armed first: wait for a NEW serial port whose hwid carries the
# MediaTek vendor id, read until the preloader says Y, send FACTFACT.
read -r -d '' HS <<'EOF' || true
import sys, time, serial
from serial.tools import list_ports

def mtk_ports():
    return {p.device for p in list_ports.comports() if "0E8D" in (p.hwid or "").upper()}

before = mtk_ports()
print("[handshake] waiting for the preloader (0E8D)", flush=True)
deadline = time.time() + 180
port = None
while time.time() < deadline:
    new = mtk_ports() - before
    if new:
        port = new.pop(); break
    time.sleep(0.05)
if not port:
    sys.exit("[handshake] no preloader in 180 s")
print(f"[handshake] {port} at {time.strftime('%X')}", flush=True)
s = serial.Serial(port, 115200, timeout=5)
try:
    c = b""
    while c != b"Y":
        c = s.read(1)
        if not c:
            sys.exit("[handshake] preloader never said Y")
    s.write(b"FACTFACT"); s.flush()
    print(f"[handshake] FACTFACT sent at {time.strftime('%X')}", flush=True)
finally:
    s.close()
EOF

python3 -c "$HS" &
HS_PID=$!

if ((REBOOT)); then
	# One open, one command, one close: never churn the mtu3 ACM port.
	echo "[reboot] sending 'reboot -f' on /dev/ttyACM0"
	python3 - <<'EOF'
import os, time, termios
from termios import VMIN, VTIME
fd = os.open('/dev/ttyACM0', os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
old = termios.tcgetattr(fd)
raw = list(old); raw[0] = raw[1] = raw[3] = 0; raw[6][VMIN] = 0; raw[6][VTIME] = 0
termios.tcsetattr(fd, termios.TCSANOW, raw)
time.sleep(0.5); os.write(fd, b'\r'); time.sleep(0.3)
os.write(fd, b'reboot -f\r'); time.sleep(1.2)
try: termios.tcsetattr(fd, termios.TCSANOW, old)
except termios.error: pass   # the port vanishes under us: expected
os.close(fd)
print("[reboot] sent", time.strftime('%X'))
EOF
else
	echo "[reboot] --no-reboot: reboot the tablet yourself now"
fi

wait "$HS_PID"

# The result: kaeru fastboot on the bus (1949:06b0), within ~30 s.
for _ in $(seq 1 40); do
	lsusb 2>/dev/null | grep -q '1949:06b0' && { echo "[ok] kaeru fastboot (1949:06b0) at $(date +%X)"; exit 0; }
	sleep 1
done
echo "[warn] no 1949:06b0 after 40 s; the tablet may have booted normally" >&2
exit 1
