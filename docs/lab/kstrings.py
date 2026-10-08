import gzip, struct, sys
for f in sys.argv[1:]:
    raw = open(f, "rb").read()
    ksz = struct.unpack_from("<I", raw, 8)[0]
    k = raw[4096:4096 + ksz]
    img = gzip.decompress(k) if k[:2] == b"\x1f\x8b" else k
    names = ["mt8188-disp-ovl", "mt8195-disp-ovl", "mt8188-disp-rdma", "mt8195-disp-rdma",
             "mt8188-disp-color", "mt8188-disp-aal", "mt8188-disp-ccorr", "mt8188-disp-gamma",
             "mt8188-disp-dither", "mt8188-disp-postmask", "mt8188-mipi-tx", "mediatek,mdp\0"]
    ver = img[img.find(b"Linux version"):][:60].split(b"(")[0]
    print(f, ver.decode(errors="replace"))
    print("   " + " ".join(f"{n.strip(chr(0))}={img.count(('mediatek,' + n if not n.startswith('mediatek') else n).encode())}" for n in names))
