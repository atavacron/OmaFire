#!/usr/bin/env python3
"""Diff the vendor panel driver's four LCM variants, so we can tell which one this unit needs.

The Android driver does not hardcode its LCD init sequence: `lcm_power_manager` (panel.dis @0x36c)
picks the table through a switch on a one-byte `.data` variable the symbol table calls `vendor_id`,
and `panel_get_modes` picks the matching mode struct. The four distinct tables are:

    index 0 (.rodata+0x2b00)  nt36523n_tg_inx_init_cmd   "nt36523n tg inx"
    index 1 (.rodata+0x4b40)  tg_inx_init_cmd            "nt36523b tg inx"   <- what we replay today
    index 5 (.rodata+0x0888)  nt36523n_kd_hsd_init_cmd   "nt36523n kd hsd"   <- also the default when
                                                                                vendor_id is -1 or >= 7
    index 6 (.rodata+0x6b20)  kd_hsd_init_cmd            "nt36523b kd hsd"

`vendor_id` starts at 0xff (-1) and is filled at runtime by `get_lcm_id` (a DCS read of the panel's
ID). Mainline DCS reads never answer on this unit, so we cannot replicate the check -- we have to
choose a table. Hence this diff: it says how much the choice actually matters.

Usage: docs/lab/diff-lcm-variants.py            (writes docs/lab/lcm-json/<variant>.json, then diffs)
"""
import json
import os
import struct
import subprocess
import sys

R = "."
KO = f"{R}/work-super/panel.ko"
OUT = f"{R}/docs/lab/lcm-json"
ENTRY = 24

VARIANTS = {
    "nt36523n_tg_inx": ("nt36523n_tg_inx_init_cmd", "NT36523N tg inx"),
    "tg_inx": ("tg_inx_init_cmd", "NT36523B tg inx"),
    "nt36523n_kd_hsd": ("nt36523n_kd_hsd_init_cmd", "NT36523N kd hsd"),
    "kd_hsd": ("kd_hsd_init_cmd", "NT36523B kd hsd"),
}
MODES = {
    "nt36523n_tg_inx": ("nt36523n_tg_inx_mode", 0x8F28),
    "tg_inx": ("tg_inx_mode", 0x8EB0),
    "nt36523n_kd_hsd": ("nt36523n_kd_hsd_mode", None),
    "kd_hsd": ("kd_hsd_mode", 0x8E38),
}


def sh(*a):
    return subprocess.run(a, capture_output=True, text=True, check=True).stdout


def decode(variant, symbol):
    path = f"{OUT}/{variant}.json"
    subprocess.run([sys.executable, f"{R}/docs/lab/decode-vendor-lcm-init.py", KO, symbol,
                    "--json", path], capture_output=True, check=True)
    d = json.load(open(path))
    writes, delays = [], []
    for e in d["entries"]:
        if e.get("error"):
            sys.exit(f"{variant}: entry {e['index']} failed to decode")
        if e.get("type") == 1:
            if not writes:
                sys.exit(f"{variant}: delay before any write")
            delays[-1] = e["delay_ms"]
            continue
        writes.append((int(e["cmd"], 16), bytes.fromhex(e["payload"])))
        delays.append(0)
    return writes, delays


def mode_fields(symbol):
    """The vendor mode struct: u32 clock (kHz) then u16 timing fields, 120 bytes total."""
    syms = {}
    for line in sh("readelf", "-sW", KO).splitlines():
        m = None
        import re
        m = re.match(r"\s*\d+:\s+([0-9a-f]+)\s+(\d+)\s+(\S+)\s+\S+\s+\S+\s+(\d+)\s+(\S+)", line)
        if m:
            syms[m.group(5)] = (int(m.group(4)), int(m.group(1), 16), int(m.group(2)))
    if symbol not in syms:
        return None
    ndx, addr, size = syms[symbol]
    secs = {}
    import re as _re
    for line in sh("readelf", "-SW", KO).splitlines():
        m = _re.match(r"\s*\[\s*(\d+)\]\s+(\S+)\s+(\S+)\s+([0-9a-f]+)\s+([0-9a-f]+)\s+([0-9a-f]+)", line)
        if m:
            secs[int(m.group(1))] = (m.group(2), int(m.group(4), 16), int(m.group(5), 16), int(m.group(6), 16))
    _, _, off, secsize = secs[ndx]
    blob = open(KO, "rb").read()
    raw = blob[off + addr: off + addr + size]
    clock = struct.unpack_from("<I", raw, 0)[0]
    fields = struct.unpack_from("<%dH" % min(16, (size - 4) // 2), raw, 4)
    return clock, fields


def main():
    os.makedirs(OUT, exist_ok=True)
    tables = {}
    for variant, (symbol, label) in VARIANTS.items():
        writes, delays = decode(variant, symbol)
        tables[variant] = (writes, delays)
        print(f"{variant:<16} {label:<16} {len(writes):>3} writes, "
              f"{sum(len(p) + 1 for _, p in writes):>5} bytes, delays {[d for d in delays if d]}")

    print("\n-- how much do the tables differ? (alignment-aware) --")
    import difflib
    for a, b in (("tg_inx", "nt36523n_tg_inx"), ("tg_inx", "kd_hsd"), ("nt36523n_tg_inx", "kd_hsd")):
        wa, _ = tables[a]
        wb, _ = tables[b]
        sm = difflib.SequenceMatcher(a=wa, b=wb, autojunk=False)
        same = sum(bl.size for bl in sm.get_matching_blocks())
        print(f"  {a} ({len(wa)}) vs {b} ({len(wb)}): {same} entries common "
              f"({100 * same / max(len(wa), len(wb)):.0f}% of the longer), "
              f"{len([o for o in sm.get_opcodes() if o[0] != 'equal'])} edit blocks")
        shown = 0
        for tag, i1, i2, j1, j2 in sm.get_opcodes():
            if tag == "equal":
                continue
            print(f"    {tag.upper():<8} {a}[{i1}:{i2}] vs {b}[{j1}:{j2}]")
            for k in range(i1, min(i2, i1 + 4)):
                print(f"        {a}[{k}] = 0x{wa[k][0]:02x} {wa[k][1].hex()}")
            for k in range(j1, min(j2, j1 + 4)):
                print(f"        {b}[{k}] = 0x{wb[k][0]:02x} {wb[k][1].hex()}")
            shown += 1
            if shown >= 8:
                print("        ... (further blocks elided)")
                break

    print("\n-- mode structs (clock kHz + u16 timing fields) --")
    for variant, (symbol, _) in MODES.items():
        m = mode_fields(symbol)
        if m is None:
            print(f"  {variant:<16} {symbol}: not present in this module")
            continue
        clock, fields = m
        print(f"  {variant:<16} clock={clock} kHz  fields={list(fields)}")

    print("\n-- delays per variant (ms, non-zero) --")
    for variant, (writes, delays) in tables.items():
        nz = [(i, hex(writes[i][0]), d) for i, d in enumerate(delays) if d]
        print(f"  {variant:<16} {nz}")
    return 0


sys.exit(main())
