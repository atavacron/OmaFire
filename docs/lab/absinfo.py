import fcntl, struct, sys
dev = sys.argv[1]
fd = open(dev, "rb")
for code, name in ((0, "ABS_X"), (1, "ABS_Y")):
    req = (2 << 30) | (24 << 16) | (ord("E") << 8) | (0x40 + code)
    buf = fcntl.ioctl(fd, req, bytes(24))
    val, mn, mx, fuzz, flat, res = struct.unpack("6i", buf)
    print(f"{name} min={mn} max={mx} res={res}")
