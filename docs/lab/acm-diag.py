#!/usr/bin/env python3
"""acm-diag.py - measure the ACM stream: rate, and what the bytes actually are."""
import os, time, termios, select, collections

DEV = "/dev/ttyACM0"
fd = os.open(DEV, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
iflag, oflag, cflag, lflag, ispeed, ospeed, cc = termios.tcgetattr(fd)
cc = list(cc); cc[termios.VMIN] = 0; cc[termios.VTIME] = 0
termios.tcsetattr(fd, termios.TCSANOW,
                  [0, 0, termios.CS8 | termios.CREAD | termios.CLOCAL, 0, ispeed, ospeed, cc])

buf = bytearray()
t0 = time.time()
while time.time() - t0 < 3.0:
    r, _, _ = select.select([fd], [], [], 0.2)
    if r:
        try:
            c = os.read(fd, 65536)
        except OSError:
            continue
        if c:
            buf += c
el = time.time() - t0
print(f"captured {len(buf):,} bytes in {el:.1f}s  -> {len(buf)/el/1000:.0f} kB/s")

# byte histogram of the interesting classes
nl = buf.count(b'\n'); cr = buf.count(b'\r')
print(f"newlines={nl:,}  CR={cr:,}  printable_other={sum(1 for b in buf if 32 <= b < 127 and b != 10 and b != 13):,}")

txt = buf.decode("utf-8", "replace")
lines = [l for l in txt.replace("\r", "\n").split("\n") if l.strip()]
cnt = collections.Counter(l.strip() for l in lines)
print(f"\ndistinct non-empty lines: {len(cnt)}")
print("top 12 lines by frequency:")
for l, n in cnt.most_common(12):
    print(f"  {n:7,d} x {l[:90]!r}")

# any real text in there (i.e. is it purely prompts, or is there a command loop)?
real = [l for l in cnt if not set(l) <= set("~# >")]
print(f"\nlines that are NOT just prompt chars: {len(real)}")
for l in real[:15]:
    print(f"  {cnt[l]:7,d} x {l[:100]!r}")
os.close(fd)
