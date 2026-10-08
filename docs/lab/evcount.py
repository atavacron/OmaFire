import collections, os, select, struct, sys, time
secs = float(sys.argv[1])
fds = {os.open(f"/dev/input/{n}", os.O_RDONLY | os.O_NONBLOCK): n for n in sys.argv[2:]}
counts = {n: collections.Counter() for n in fds.values()}
end = time.time() + secs
while time.time() < end:
    r, _, _ = select.select(list(fds), [], [], 0.5)
    for fd in r:
        data = os.read(fd, 24 * 64)
        for i in range(0, len(data) - 23, 24):
            _, _, t, c, v = struct.unpack("qqHHi", data[i:i + 24])
            if t:
                counts[fds[fd]][(t, c)] += 1
for n, c in counts.items():
    print(n, sum(c.values()), " ".join(f"{t}:{hex(k)}={v}" for (t, k), v in sorted(c.items())))
