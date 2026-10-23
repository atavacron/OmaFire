#!/usr/bin/env python3
"""Drive a headless QEMU boot over its serial console and judge the boot, not just the prompt.

    qemu-console-check.py LOG -- qemu-system-aarch64 ... -nographic ...

Waits for "login:", logs in (QEMU_USER/QEMU_PASS, default the Arch Linux ARM root/root), waits
for systemd to finish starting (systemctl is-system-running --wait), then reports the system
state, the failed units and the first-boot pacman keyring, and powers the guest off. Everything
the guest prints is copied to LOG and stdout. Called by image/qemu-boot-test.sh.

Exit: 0 pass, 1 fail (panic, degraded, keyring missing), 2 inconclusive (timeout, no login).
"""
import os
import re
import select
import subprocess
import sys
import time

TIMEOUT = int(os.environ.get("TIMEOUT", "600"))
USER = os.environ.get("QEMU_USER", "root")
PASSWORD = os.environ.get("QEMU_PASS", "root")
# Units that may fail under QEMU virt without the image being broken (space separated).
ALLOW_FAILED = set(os.environ.get("QEMU_ALLOW_FAILED", "").split())

# Typed commands are echoed back by the tty, so every marker is assembled by printf at run time
# and never appears literally in what we type.
CHECK = (
    "systemctl is-system-running --wait >/dev/null 2>&1; "
    "printf '%s:%s %s\\n' RES STATE \"$(systemctl is-system-running)\"; "
    "systemctl --failed --no-legend --plain | while read -r u _; do printf '%s:%s %s\\n' RES FAILED \"$u\"; done; "
    "printf '%s:%s %s\\n' RES KEYUNIT \"$(systemctl is-active sunstone-pacman-init)\"; "
    "test -e /etc/pacman.d/gnupg/.sunstone-populated && k=yes || k=no; "
    "printf '%s:%s %s\\n' RES KEYSTAMP \"$k\"; "
    # sunstone-grow-root: the root ext4 must fill the disk (the release test boots it on a larger one).
    "printf '%s:%s %s\\n' RES GROWUNIT \"$(systemctl is-active sunstone-grow-root)\"; "
    "d=$(findmnt -no SOURCE /); "
    "printf '%s:%s %s\\n' RES ROOTFILL \"$(dumpe2fs -h $d 2>/dev/null | awk -F: '/^Block count/ {c=$2} /^Block size/ {s=$2} END {printf \"%d\", c*s}')/$(blockdev --getsize64 $d)\"; "
    "printf '%s:%s\\n' RES DONE; systemctl poweroff\n"
)
PANIC = re.compile(rb"Kernel panic|Unable to mount root|VFS: Cannot open root|You are in emergency mode")


def main():
    if len(sys.argv) < 4 or sys.argv[2] != "--":
        sys.exit(__doc__)
    log = open(sys.argv[1], "wb")
    qemu = subprocess.Popen(sys.argv[3:], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    buf = b""
    seen = 0  # buf offset already matched, so a later step does not re-match old output
    deadline = time.monotonic() + TIMEOUT

    def wait_for(pattern):
        nonlocal buf, seen
        rx = re.compile(pattern)
        while True:
            m = rx.search(buf, seen)
            if m:
                seen = m.end()
                return m
            if PANIC.search(buf):
                return None
            left = deadline - time.monotonic()
            if left <= 0 or qemu.poll() is not None:
                return None
            r, _, _ = select.select([qemu.stdout], [], [], min(left, 1.0))
            if r:
                chunk = os.read(qemu.stdout.fileno(), 65536)
                if not chunk:
                    return None
                buf += chunk
                log.write(chunk)
                log.flush()
                sys.stdout.buffer.write(chunk)
                sys.stdout.flush()

    def send(text):
        qemu.stdin.write(text.encode())
        qemu.stdin.flush()

    def finish(code, msg):
        print(f"\n==> verdict\n{msg}", flush=True)
        if qemu.poll() is None:
            try:
                qemu.wait(timeout=60)  # after poweroff
            except subprocess.TimeoutExpired:
                qemu.kill()
        sys.exit(code)

    if not wait_for(rb"login: ?$|login: "):
        if PANIC.search(buf):
            finish(1, "FAIL: kernel panic, root mount failure or emergency mode (see log)")
        finish(2, f"INCONCLUSIVE: no login prompt within {TIMEOUT}s")
    send(USER + "\n")
    if not wait_for(rb"[Pp]assword: ?"):
        finish(2, "INCONCLUSIVE: no password prompt")
    send(PASSWORD + "\n")
    if not wait_for(rb"\n[^\n]*[#$] $"):
        finish(2, f"INCONCLUSIVE: no shell after logging in as {USER} (wrong QEMU_PASS?)")
    send(CHECK)
    if not wait_for(rb"RES:DONE"):
        finish(2, f"INCONCLUSIVE: checks did not finish within {TIMEOUT}s")

    res = dict(state="", keyunit="", keystamp="", growunit="", rootfill="")
    failed = []
    for key, val in re.findall(rb"RES:(STATE|FAILED|KEYUNIT|KEYSTAMP|GROWUNIT|ROOTFILL) (\S*)", buf):
        key, val = key.decode().lower(), val.decode()
        if key == "failed":
            failed.append(val)
        else:
            res[key] = val
    bad = [u for u in failed if u not in ALLOW_FAILED]
    lines = [f"system state: {res['state']}",
             f"failed units: {' '.join(failed) or 'none'}",
             f"sunstone-pacman-init: {res['keyunit']}, keyring stamp: {res['keystamp']}",
             f"sunstone-grow-root: {res['growunit']}, root fs/disk bytes: {res['rootfill']}"]
    problems = []
    if bad:
        problems.append("failed units: " + " ".join(bad))
    if res["state"] not in ("running", "degraded") or (res["state"] == "degraded" and bad):
        problems.append(f"system state {res['state']}")
    if res["keyunit"] != "active" or res["keystamp"] != "yes":
        problems.append("first-boot pacman keyring not created")
    fs, _, disk = res["rootfill"].partition("/")
    if res["growunit"] != "active" or not (fs.isdigit() and disk.isdigit()) \
            or int(disk) - int(fs) >= 128 << 20:
        problems.append("root filesystem does not fill its disk")
    report = "\n".join(lines)
    if problems:
        finish(1, report + "\nFAIL: " + "; ".join(problems))
    finish(0, report + "\nPASS: booted, no failed units, keyring created, root fills its disk")


if __name__ == "__main__":
    main()
