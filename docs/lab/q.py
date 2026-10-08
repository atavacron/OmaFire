#!/usr/bin/env python3
"""q.py - run one shell command on the tablet over the ACM console and print clean output.

The console is polluted with OSC 3008 escape sequences (systemd shell integration) and
mirrored echo, which is why piping acm.py output through grep kept returning nothing even
when the tablet was answering. This strips both, brackets the reply with sentinels, and
exits non-zero if the tablet did not answer.

usage: ACM_DEV=/dev/ttyACM0 q.py '<shell command>'
"""
import os
import pty
import re
import select
import sys
import time

DEV = os.environ.get("ACM_DEV", "/dev/ttyACM0")
SENTINEL = "QEND"

fd = os.open(DEV, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
pty.setraw(fd)


def drain(idle=0.6):
    out = b""
    while select.select([fd], [], [], idle)[0]:
        try:
            chunk = os.read(fd, 65536)
        except BlockingIOError:
            break
        if not chunk:
            break
        out += chunk
    return out


def clean(raw):
    txt = raw.decode("utf-8", "replace")
    txt = re.sub(r"\x1b\][^\x1b]*\x1b\\", "", txt)   # OSC ... ST
    txt = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", txt)  # CSI
    txt = txt.replace("\r", "")
    lines = [ln for ln in txt.split("\n")]
    # drop the echoed command line and the prompt
    lines = [ln for ln in lines if SENTINEL not in ln or ln.strip() != SENTINEL]
    return "\n".join(ln for ln in lines if ln.strip() not in ("~ #", "#", ""))


cmd = sys.argv[1]
drain()
os.write(fd, f"{cmd}\necho {SENTINEL}\n".encode())
deadline = time.time() + 40
buf = b""
while time.time() < deadline:
    buf += drain()
    if SENTINEL in buf.decode("utf-8", "replace"):
        break
os.close(fd)

out = clean(buf)
print(out.strip())
sys.exit(0 if SENTINEL in buf.decode("utf-8", "replace") else 1)
