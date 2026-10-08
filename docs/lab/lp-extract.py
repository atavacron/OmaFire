#!/usr/bin/env python3
"""lp-extract.py - minimal READ-ONLY Android liblp (super.img) reader.

Parses the LP geometry (0x1000) + metadata header (0x3000, v1.0/1.2 layout,
structs per AOSP fs_mgr/liblp metadata_format.h) and either lists logical
partitions or streams one out via its linear extents. Never writes the image.

Usage:
  lp-extract.py super.img --list
  lp-extract.py super.img PARTNAME out.img

Multi-extent partitions are concatenated in logical order; ZERO extents
materialize as holes (ftruncate), so output stays sparse.
"""
import os
import struct
import sys

GEOM_OFF = 0x1000
META_OFF = 0x3000          # slot 0, primary (verified: magic 0x414C5030 @0x3000)
LP_HEADER_MAGIC = 0x414C5030
LP_TARGET_LINEAR = 0
CHUNK = 8 << 20


def die(msg):
    sys.exit(f"lp-extract: {msg}")


def u32(b, o):
    return struct.unpack_from("<I", b, o)[0]


def u64(b, o):
    return struct.unpack_from("<Q", b, o)[0]


def parse(img):
    img.seek(GEOM_OFF)
    geom = img.read(52)
    if len(geom) < 52 or geom[:4] != b"gDla":
        die("geometry magic not found at 0x1000")
    g = dict(struct_size=u32(geom, 4),
             metadata_max=u32(geom, 40),
             slots=u32(geom, 44),
             logical_block=u32(geom, 48))

    img.seek(META_OFF)
    head = img.read(16)
    magic, major, minor, hsize = struct.unpack_from("<IHHI", head)
    if magic != LP_HEADER_MAGIC:
        die(f"metadata magic {magic:#x} != {LP_HEADER_MAGIC:#x}")
    img.seek(META_OFF)
    hdr = img.read(hsize)
    tables_size = u32(hdr, 44)
    desc = {}
    for name, off in (("partitions", 80), ("extitions", 92),
                      ("groups", 104), ("block_devices", 116)):
        key = "extents" if name == "extitions" else name
        desc[key] = dict(offset=u32(hdr, off), num=u32(hdr, off + 4),
                         esize=u32(hdr, off + 8))

    def table(key):
        d = desc[key]
        img.seek(META_OFF + hsize + d["offset"])
        return img.read(d["num"] * d["esize"]), d

    raw, _ = table("partitions")
    parts = []
    for i in range(desc["partitions"]["num"]):
        e = raw[i * 52:(i + 1) * 52]
        name = e[:36].split(b"\0", 1)[0].decode("ascii", "replace")
        parts.append(dict(name=name, attrs=u32(e, 36),
                          first=u32(e, 40), num=u32(e, 44), group=u32(e, 48)))
    raw, _ = table("extents")
    exts = []
    for i in range(desc["extents"]["num"]):
        e = raw[i * 24:(i + 1) * 24]
        exts.append(dict(sectors=u64(e, 0), etype=u32(e, 8),
                         target=u64(e, 12), src=u32(e, 20)))
    raw, _ = table("groups")
    groups = []
    for i in range(desc["groups"]["num"]):
        e = raw[i * 48:(i + 1) * 48]
        groups.append(e[:36].split(b"\0", 1)[0].decode("ascii", "replace"))
    raw, _ = table("block_devices")
    devs = []
    for i in range(desc["block_devices"]["num"]):
        e = raw[i * 64:(i + 1) * 64]
        devs.append(dict(first_sector=u64(e, 0), size=u64(e, 16),
                         name=e[24:60].split(b"\0", 1)[0].decode("ascii", "replace")))
    return g, dict(header_size=hsize, tables_size=tables_size, desc=desc,
                   parts=parts, exts=exts, groups=groups, devs=devs)


def main():
    if len(sys.argv) < 3:
        die(__doc__)
    path = sys.argv[1]
    img = open(path, "rb")
    geom, meta = parse(img)
    parts, exts = meta["parts"], meta["exts"]

    if sys.argv[2] == "--list":
        print(f"geometry: metadata_max={geom['metadata_max']} slots={geom['slots']} "
              f"logical_block={geom['logical_block']}")
        print(f"header: size={meta['header_size']} tables_size={meta['tables_size']} "
              f"descriptors={meta['desc']}")
        print(f"groups: {meta['groups']}")
        print(f"block_devices: {meta['devs']}")
        for p in parts:
            n = sum(exts[i]["sectors"] for i in range(p["first"],
                                                      p["first"] + p["num"]))
            print(f"partition {p['name']:12s} extents={p['num']} "
                  f"first={p['first']} size={n * 512} attrs={p['attrs']:#x} "
                  f"group={p['groups'] if 'groups' in p else p['group']}")
        return

    want, out = sys.argv[2], sys.argv[3]
    p = next((x for x in parts if x["name"] == want), None)
    if not p:
        die(f"no partition {want!r}; have {[x['name'] for x in parts]}")
    with open(out, "wb") as f:
        pos = 0
        for i in range(p["first"], p["first"] + p["num"]):
            e = exts[i]
            length = e["sectors"] * 512
            if e["etype"] == 1:                       # ZERO -> hole
                pos += length
                continue
            if e["etype"] != LP_TARGET_LINEAR:
                die(f"extent {i}: unsupported type {e['etype']}")
            img.seek(e["target"] * 512)
            left = length
            while left:
                buf = img.read(min(CHUNK, left))
                if not buf:
                    die(f"extent {i}: short read on source image")
                f.seek(pos)
                f.write(buf)
                pos += len(buf)
                left -= len(buf)
        f.truncate(pos)
    print(f"extracted {want} -> {out} ({os.path.getsize(out)} bytes, "
          f"sparse={os.stat(out).st_blocks * 512 < os.stat(out).st_size})")


if __name__ == "__main__":
    main()
