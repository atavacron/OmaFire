#!/usr/bin/env python3
"""Decode an MTK-vendor panel "init cmd" table out of a vendor .ko into DCS writes.

Vendor LCM modules (e.g. panel-nt36523b_wuxga_dsi_vdo.ko) carry their panel init sequence as an
array of 24-byte entries:

    +0   8 B   flags/type           (not used by the walker)
    +8   8 B   length               total bytes of the payload, including the command byte
    +16  8 B   const u8 *data       data[0] = DCS command, data[1..] = its parameters

The walker (`panel_init_dcs_cmd`) does, per entry:

    madd x9, i, 24, table     ; entry = table + i*24
    ldr  x9, [x9, #16]        ; u8 *data
    sub  x3, len, #1          ; payload length
    ldrb w1, [x9], #1         ; cmd = *data++
    bl   mipi_dsi_dcs_write(dsi, cmd, data, payload_len)

and stops at the first entry whose length is zero. The table itself sits in .rodata (so its pointer
fields read as zeros on disk and are filled by R_AARCH64_ABS64 relocations), while the payload byte
arrays live in `.data..compoundliteral.<n>`.

GOTCHA that cost a debugging round: in a *relocatable* object every section has sh_addr == 0, so
"which section contains this address" is meaningless. The only reliable handle is the symbol's
section index (readelf's Ndx column) — resolve each symbol through its own Ndx.

Usage:
    python3 docs/lab/decode-vendor-lcm-init.py work-super/panel.ko kd_hsd_init_cmd [--json out.json]
"""
import argparse
import json
import re
import struct
import subprocess
import sys

ENTRY = 24
TYPE_OFF = 0
LEN_OFF = 8
PTR_OFF = 16
# Entry types, from the vendor walker `panel_init_dcs_cmd` (work-super/panel.dis @0xa48):
#   type 0 -> mipi_dsi_dcs_write(dsi, data[0], &data[1], length - 1)
#   type 1 -> msleep(data[0])        ("ldrb w0, [x8]; bl msleep")
# A type-1 entry carries a *millisecond delay*, not a command. Our first pass ignored the type
# field and replayed them as writes, which both dropped the panel's own settling delays and sent
# the delay byte to the panel as a bogus DCS command (0x11 -> 100 ms and 0x29 -> 5 ms in tg_inx).
TYPE_WRITE = 0
TYPE_DELAY = 1


def sh(*args):
    return subprocess.run(args, capture_output=True, text=True, check=True).stdout


def sections(ko):
    """ndx -> (name, addr, file_offset, size)"""
    out = {}
    for line in sh("readelf", "-SW", ko).splitlines():
        m = re.match(r"\s*\[\s*(\d+)\]\s+(\S+)\s+(\S+)\s+([0-9a-f]+)\s+([0-9a-f]+)\s+([0-9a-f]+)", line)
        if m:
            out[int(m.group(1))] = (m.group(2), int(m.group(4), 16), int(m.group(5), 16), int(m.group(6), 16))
    return out


def symbols(ko):
    """name -> (ndx, addr, size)"""
    out = {}
    for line in sh("readelf", "-sW", ko).splitlines():
        m = re.match(r"\s*\d+:\s+([0-9a-f]+)\s+(\d+)\s+(\S+)\s+\S+\s+\S+\s+(\d+)\s+(\S+)", line)
        if m:
            out[m.group(5)] = (int(m.group(4)), int(m.group(1), 16), int(m.group(2)))
    return out


def relocs(ko):
    """[(offset, type, symbol)]"""
    out = []
    for line in sh("readelf", "-rW", ko).splitlines():
        m = re.match(r"\s*([0-9a-f]{8,})\s+[0-9a-f]+\s+(R_AARCH64_\S+)\s+([0-9a-f]+)\s+(\S+)", line)
        if m:
            out.append((int(m.group(1), 16), m.group(2), m.group(4)))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ko")
    ap.add_argument("symbol", help="table symbol, e.g. kd_hsd_init_cmd")
    ap.add_argument("--json", help="also write the decoded sequence here")
    ap.add_argument("--limit", type=int, default=0, help="print at most N entries (0 = all)")
    a = ap.parse_args()

    secs = sections(a.ko)
    syms = symbols(a.ko)
    if a.symbol not in syms:
        sys.exit(f"symbol {a.symbol} not in {a.ko}")
    tndx, taddr, tsize = syms[a.symbol]
    with open(a.ko, "rb") as f:
        blob = f.read()

    def bytes_at(ndx, addr, n):
        """file bytes for `n` bytes at (section ndx, section-relative addr)"""
        if ndx not in secs:
            return None
        _, _, off, size = secs[ndx]
        if addr + n > size:
            return None
        return blob[off + addr: off + addr + n]

    ptr = {}
    for off, typ, sym in relocs(a.ko):
        if typ == "R_AARCH64_ABS64" and taddr <= off < taddr + tsize:
            ptr[off - taddr] = sym

    entries, i = [], 0
    while i * ENTRY < tsize:
        base = i * ENTRY
        raw = bytes_at(tndx, taddr + base, ENTRY)
        if raw is None:
            break
        length = struct.unpack_from("<Q", raw, LEN_OFF)[0]
        if length == 0:
            break
        etype = struct.unpack_from("<I", raw, TYPE_OFF)[0]
        tsym = ptr.get(base + PTR_OFF)
        if tsym is None or tsym not in syms:
            entries.append({"index": i, "length": length, "cmd": None, "payload": None,
                            "error": f"no data pointer (reloc target {tsym})"})
            i += 1
            continue
        dndx, daddr, dsize = syms[tsym]
        nb = bytes_at(dndx, daddr, length)
        if nb is None and dsize >= length:
            nb = bytes_at(dndx, daddr, dsize)
        if nb is None:
            entries.append({"index": i, "length": length, "cmd": None, "payload": None,
                            "error": f"cannot read {tsym} (ndx {dndx})"})
        else:
            entries.append({
                "index": i, "length": length, "type": etype, "cmd": f"0x{nb[0]:02x}",
                "payload": nb[1:length].hex(), "data": nb[:length].hex(), "target": tsym,
                "delay_ms": nb[0] if etype == TYPE_DELAY else 0,
            })
        i += 1

    total = sum(e["length"] for e in entries if e.get("length"))
    print(f"# {a.symbol}: {len(entries)} entries, {total} bytes of DCS data "
          f"(table {tsize} B, ndx {tndx} = {secs.get(tndx, ('?',))[0]})")
    for e in (entries if not a.limit else entries[:a.limit]):
        if e.get("error"):
            print(f"  [{e['index']:3d}] len={e['length']:3d}  !! {e['error']}")
        else:
            p = e["payload"]
            print(f"  [{e['index']:3d}] len={e['length']:3d}  cmd={e['cmd']}  payload="
                  f"{p if len(p) <= 32 else p[:32] + '…'}")
    if a.limit and len(entries) > a.limit:
        print(f"  … {len(entries) - a.limit} more entries")
    if a.json:
        with open(a.json, "w") as f:
            json.dump({"symbol": a.symbol, "ko": a.ko, "entries": entries}, f, indent=1)
        print(f"# wrote {a.json}")


if __name__ == "__main__":
    main()
