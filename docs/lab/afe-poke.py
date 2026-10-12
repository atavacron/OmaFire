# AFE register access via /dev/mem, only while the AFE is active.
#   afe-poke.py OFF            read
#   afe-poke.py OFF =VAL       write VAL
#   afe-poke.py OFF |BITS      set bits      afe-poke.py OFF &~BITS  clear bits
import mmap, os, struct, sys
base, off = 0x10b10000, int(sys.argv[1], 16)
fd = os.open("/dev/mem", os.O_RDWR | os.O_SYNC)
m = mmap.mmap(fd, 0x8000, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=base)
v = struct.unpack_from("<I", m, off)[0]
if len(sys.argv) > 2:
    a = sys.argv[2]
    if a.startswith("="): n = int(a[1:], 16)
    elif a.startswith("|"): n = v | int(a[1:], 16)
    elif a.startswith("&~"): n = v & ~int(a[2:], 16)
    struct.pack_into("<I", m, off, n & 0xffffffff)
    print("0x%04x: 0x%08x -> 0x%08x" % (off, v, struct.unpack_from("<I", m, off)[0]))
else:
    print("0x%04x = 0x%08x" % (off, v))
