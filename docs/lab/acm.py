#!/usr/bin/env python3
"""acm.py - raw-mode ACM console helper with BOUNDED output.

Usage:
  acm.py send '<cmd>' [waittime]      # send one line, capture bounded reply
  acm.py read [waittime]              # just read (drains) for waittime secs
  acm.py ctrlc                        # send ^C to break out of shell continuation

Never prints more than MAX_BYTES. Full capture goes to /tmp/acm-last.txt
"""
import os, sys, time, termios, select, re

DEV = os.environ.get("ACM_DEV", "/dev/ttyACM0")
MAX_BYTES = 4000          # hard cap on what we PRINT
# Overridable because this host's /tmp is a tmpfs that hits a per-user quota ("Disk quota
# exceeded"), and an unhandled failure to open this dump aborted every send AFTER it had
# already printed the reply - which looked exactly like a console failure.
DUMP = os.environ.get("ACM_DUMP", "/tmp/acm-last.txt")


def open_dev():
    fd = os.open(DEV, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    attrs = termios.tcgetattr(fd)
    iflag, oflag, cflag, lflag, ispeed, ospeed, cc = attrs
    iflag = 0
    oflag = 0
    lflag = 0
    cflag = termios.CS8 | termios.CREAD | termios.CLOCAL
    cc = list(cc)
    cc[termios.VMIN] = 0
    cc[termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW,
                      [iflag, oflag, cflag, lflag, ispeed, ospeed, cc])
    return fd


def read_bounded(fd, secs):
    buf = bytearray()
    end = time.time() + secs
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.2)
        if not r:
            continue
        try:
            chunk = os.read(fd, 4096)
        except (BlockingIOError, OSError):
            continue
        if not chunk:
            continue
        buf += chunk
        if len(buf) > 400_000:      # absolute safety stop
            break
    return bytes(buf)


def read_until(fd, needle: bytes, cap: float):
    """Read until `needle` appears in the stream, or `cap` seconds elapse.

    read_bounded always drains its whole window, which is why pushing the 15.6MB boot
    image took 44 minutes: ~8s of every 9.4s per batch was spent waiting out the window
    after the device had already answered. For bulk sends we want to return the moment
    the device confirms. Returns (bytes, seen).
    """
    buf = bytearray()
    end = time.time() + cap
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.2)
        if not r:
            continue
        try:
            chunk = os.read(fd, 4096)
        except (BlockingIOError, OSError):
            continue
        if not chunk:
            continue
        buf += chunk
        if needle in buf:            # search the whole buffer: the needle can straddle reads
            return bytes(buf), True
        if len(buf) > 400_000:
            break
    return bytes(buf), False


def clean(raw):
    """Collapse the console echo noise into readable lines."""
    txt = raw.decode("utf-8", "replace").replace("\r\n", "\n").replace("\r", "\n")
    # drop bare prompt echoes and blank runs
    lines = [ln.rstrip() for ln in txt.split("\n")]
    out, prev = [], None
    for ln in lines:
        s = ln.strip()
        if s in ("~ #", "#", "~ #~ #", "") and s == prev:
            continue
        out.append(ln)
        prev = s
    return "\n".join(out).strip()


def write_all(fd, data, timeout=10.0):
    """Write with retry — the device TX can be saturated (EAGAIN) after a flood."""
    remaining = bytes(data)
    end = time.time() + timeout
    while remaining and time.time() < end:
        try:
            n = os.write(fd, remaining)
            remaining = remaining[n:]
        except BlockingIOError:
            time.sleep(0.05)
        except OSError as e:
            if e.errno in (11, 35):
                time.sleep(0.05)
            else:
                raise
    return len(remaining) == 0


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "read"
    fd = open_dev()
    try:
        if mode == "ctrlc":
            ok = write_all(fd, b"\x03")
            print(f"[ctrlc sent: {ok}]")
            time.sleep(0.5)
            raw = read_bounded(fd, 3)
        elif mode == "send":
            cmd = sys.argv[2]
            secs = float(sys.argv[3]) if len(sys.argv) > 3 else 5.0
            read_bounded(fd, 0.4)                 # drain stale
            ok = write_all(fd, cmd.encode() + b"\n")
            if not ok:
                print("[WARN: write incomplete — device TX saturated]", file=sys.stderr)
            raw = read_bounded(fd, secs)
        elif mode == "sendack":
            # write a command and return as soon as the device's sentinel shows up,
            # instead of waiting out a fixed window. exit 0 = sentinel seen.
            cmd = sys.argv[2]
            needle = sys.argv[3].encode() if len(sys.argv) > 3 else b"ACK"
            cap = float(sys.argv[4]) if len(sys.argv) > 4 else 30.0
            read_bounded(fd, 0.4)                 # drain stale
            ok = write_all(fd, cmd.encode() + b"\n")
            if not ok:
                print("[WARN: write incomplete — device TX saturated]", file=sys.stderr)
            raw, seen = read_until(fd, needle, cap)
        else:
            secs = float(sys.argv[2]) if len(sys.argv) > 2 else 4.0
            raw = read_bounded(fd, secs)
        try:
            with open(DUMP, "wb") as f:
                f.write(raw)
        except OSError as e:
            # Never let the convenience dump kill a send that already has its reply.
            print(f"[warn: could not write dump {DUMP}: {e}]", file=sys.stderr)
        txt = clean(raw)
        if len(txt) > MAX_BYTES:
            txt = txt[:MAX_BYTES] + f"\n... [truncated; {len(txt)} chars total, full at {DUMP}]"
        print(txt if txt else "(no output)")
        if mode == "sendack":
            sys.exit(0 if seen else 1)
    finally:
        os.close(fd)


if __name__ == "__main__":
    main()
