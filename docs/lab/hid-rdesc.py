#!/usr/bin/env python3
"""Decode a HID report descriptor, resolving every Input field to its usage list.

usage: hid-rdesc.py <descriptor.bin>

WHY THIS EXISTS (sunstone CTP, 2026-09-26)
   The tablet's touch events reach the kernel but never reach the compositor. The
   reason is in the descriptor: HID has no "slot" usage. Slots are implicit - a
   multitouch report is either
     protocol A: one logical collection holding a Contact Count and an array of
                 that many contact blocks, or
     protocol B: one logical collection PER SLOT, each starting with a Slot usage.
   hid-multitouch is what turns either of those into ABS_MT_SLOT. If the descriptor
   is neither - which is what this controller ships - the kernel maps the usages 1:1,
   no ABS_MT_SLOT is ever emitted, and libinput, which assigns contacts by slot,
   produces nothing at all. That is the whole touch wall, in one byte sequence.

So the question is not "is there a slot usage" but "is there a Contact Count, or a
per-slot collection". This prints every Input field with its resolved usages, then
answers that question explicitly.

Item-code reference (the low byte of a short item is bsize|btype|tag):
  0x05 UsagePage(global)  0x09/0x0a/0x0b Usage  0x15/0x16 LogicalMin/Max
  0x75 ReportSize  0x85 ReportID  0x95 ReportCount  0x55 UsagePage(local)
  0x81 Input  0x91 Output  0xB1 Feature  0xA1 Collection  0xC0 EndCollection
"""
import sys

PAGE = {
    0x01: "GenericDesktop", 0x02: "Sim", 0x03: "Keyboard", 0x04: "Keypad",
    0x05: "LCD", 0x06: "Consumer", 0x07: "Button", 0x09: "Button",
    0x0C: "Digitizer", 0x0D: "Digitizer", 0x0F: "Consumer", 0x11: "Consumer",
    0xFF: "Vendor",
}

DIG = {
    0x01: "Pen", 0x02: "Finger", 0x03: "Pen", 0x04: "TouchScreen",
    0x05: "ContactID", 0x06: "ContactCount", 0x09: "ContactCount",
    0x11: "Width", 0x12: "Height", 0x14: "Slot", 0x22: "TipSwitch",
    0x25: "ContactIdentifier", 0x26: "ContactCount", 0x30: "X", 0x31: "Y",
    0x32: "Pressure", 0x33: "Distance", 0x34: "Azimuth", 0x35: "TiltX",
    0x36: "TiltY", 0x39: "Width", 0x3A: "Height", 0x3B: "Pressure",
    0x42: "TipSwitch", 0x44: "TipSwitch", 0x45: "TipSwitch",
    0x48: "Width", 0x49: "Height", 0x51: "ContactID", 0x52: "ContactID",
}

# Digitizer usage -> the kernel code it becomes on this device
DIG2ABS = {
    0x30: "ABS_X", 0x31: "ABS_Y", 0x32: "ABS_PRESSURE", 0x3B: "ABS_PRESSURE",
    0x33: "ABS_DISTANCE", 0x34: "ABS_MT_ORIENTATION",
    0x48: "ABS_MT_TOUCH_MAJOR", 0x49: "ABS_MT_TOUCH_MINOR",
    0x11: "ABS_MT_TOUCH_MAJOR", 0x12: "ABS_MT_TOUCH_MINOR",
    0x51: "ABS_MT_TRACKING_ID", 0x52: "ABS_MT_TRACKING_ID",
    0x22: "BTN_TOUCH", 0x42: "BTN_TOUCH", 0x44: "BTN_TOUCH", 0x45: "BTN_TOUCH",
}


def uname(page, usage):
    if page in (0x0C, 0x0D) and usage in DIG:
        return "%s[%s]" % (DIG[usage], DIG2ABS.get(usage, "-"))
    if page in (0x07, 0x09) and 1 <= usage <= 16:
        return "Button%d" % (usage - 1)
    if page == 0x01:
        return {0: "Pointer", 1: "Mouse", 2: "Joystick", 4: "Tablet",
                6: "Keyboard", 0x0D: "Digitizer"}.get(usage, "GD_0x%02x" % usage)
    return "page%02x:0x%02x" % (page, usage)


def main():
    data = open(sys.argv[1], "rb").read()
    print("descriptor: %d bytes\n" % len(data))

    i = 0
    gpage = 0x01
    lpage = None
    usage = 0
    rsize = ncount = 0
    report_id = None
    pending = []
    inputs = []                 # (report_id, flags, size, count, usages)
    coll = None                 # usages of the logical collection being read
    depth = 0

    while i < len(data):
        b = data[i]
        if b == 0xFE:
            nbytes = data[i + 1]
            i += 4 if nbytes == 0x03 else 2 + nbytes
            continue
        size = [0, 1, 2, 4][b & 3]
        val = int.from_bytes(data[i + 1:i + 1 + size], "little") if size else 0

        if b in (0x09, 0x0A, 0x0B):                       # Usage
            if size == 2:
                gpage = val & 0xFFFF
            else:
                pending.append((lpage if lpage is not None else gpage, val))
        elif b == 0x05:                                    # Usage Page (global)
            gpage = val
        elif b == 0x55:                                    # Usage Page (local, next item only)
            lpage = val
        elif b == 0x75:
            rsize = val
        elif b == 0x95:
            ncount = val
        elif b == 0x85:
            report_id = val
        elif b == 0xA1:                                    # Collection
            depth += 1
            if depth == 3:
                coll = []
        elif b == 0xC0:                                    # End Collection
            if depth == 3 and coll is not None and not pending:
                inputs.append(("COLL", report_id, 0, rsize, ncount, list(coll)))
            depth = max(0, depth - 1)
            if depth <= 2:
                coll = None
        elif b in (0x81, 0x91, 0xB1):                      # Input / Output / Feature
            if b == 0x81 and not (val & 0x01) and pending:  # data or variable, not padding
                inputs.append(("Input", report_id, val, rsize, ncount, list(pending)))
                if coll is not None:
                    coll.extend(pending)
            pending = []
        i += 1 + size
        if b in (0x81, 0x91, 0xB1, 0xC0):
            lpage = None

    by_id = {}
    for kind, rid, flags, sz, cnt, ul in inputs:
        if kind == "Input":
            by_id.setdefault(rid, []).append((flags, sz, cnt, ul))

    for rid in sorted(by_id, key=lambda x: (x is None, x)):
        print("=== report id %s ===" % (rid if rid else "0 (no id)"))
        cc = slot = False
        for flags, sz, cnt, ul in by_id[rid]:
            names = [uname(p, u) for p, u in ul]
            for p, u in ul:
                if p in (0x0C, 0x0D) and u in (0x06, 0x09, 0x26):
                    cc = True
                if p in (0x0C, 0x0D) and u == 0x14:
                    slot = True
            print("   %s size=%-2d count=%-2d  %s"
                  % ("Var" if flags & 0x10 else "Arr", sz, cnt,
                     " ".join(dict.fromkeys(names))))
        if cc:
            v = "protocol A (Contact Count) -> hid-multitouch DOES emit ABS_MT_SLOT"
        elif slot:
            v = "protocol B (per-slot Slot usage) -> hid-multitouch DOES emit ABS_MT_SLOT"
        else:
            v = ("NEITHER Contact Count nor Slot usage -> usages map 1:1, "
                 "NO ABS_MT_SLOT is ever emitted")
        print("   -> %s\n" % v)

    colls = [(rid, ul) for kind, rid, _, _, _, ul in inputs if kind == "COLL"]
    if colls:
        print("=== logical collections: %d ===" % len(colls))
        sigs = {}
        for rid, ul in colls:
            sigs.setdefault(tuple(ul), []).append(rid)
        for key, rids in sigs.items():
            print("   %2d x  report %-5s %s"
                  % (len(rids), rids[0],
                     " ".join(dict.fromkeys(uname(p, u) for p, u in key))))
    return 0


sys.exit(main())
