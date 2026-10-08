#!/usr/bin/env python3
"""add-dtbo-sink.py - make a mainline-style base DTB accept Amazon's dtbo.

LK always applies the p10 dtbo entry with id 3 to our base, and hangs before handoff if
that fails (docs/DTB-PORT.md section 1). That entry resolves 123 labels through
__fixups__. Our DTB is compiled without -@, and this tool adds:

  /sunstone-dtbo-sink { status = "disabled"; s0 { phandle }; s1 { ... }; ... }
  /__symbols__        { <label> = "/sunstone-dtbo-sink/sN"; ... }

so every vendor fragment lands in a disabled subtree that the kernel never populates.
Sink nodes have neutral names, so name-based lookups (such as "thermal-zones") cannot
find them.

Exception, in REAL_TARGETS: `chosen` points at the real /chosen. The vendor fragment
fragments there set only bootargs_ext = "clk_ignore_unused pd_ignore_unused", which LK
appends to the cmdline (the same as today), and version = "dvt". The tool refuses any REAL_TARGETS fragment that carries
anything else.

    add-dtbo-sink.py IN.dtb DTBO.img OUT.dtb
"""
import struct, sys

import libfdt

SINK = "sunstone-dtbo-sink"
REAL_TARGETS = {"chosen": ("/chosen", {"bootargs_ext", "version"})}


def be32(b, off):
    return struct.unpack_from(">I", b, off)[0]


def dtbo_entry(dtbo, want_id=3):
    count, entries_off, entry_size = be32(dtbo, 16), be32(dtbo, 12), be32(dtbo, 8)
    for i in range(count):
        e = entries_off + i * entry_size
        if be32(dtbo, e + 8) == want_id:
            return dtbo[be32(dtbo, e + 4):be32(dtbo, e + 4) + be32(dtbo, e)]
    sys.exit(f"no dtbo entry with id {want_id}")


def props(f, node):
    out = []
    p = f.first_property_offset(node, libfdt.QUIET_NOTFOUND)
    while p >= 0:
        out.append(f.get_property_by_offset(p))
        p = f.next_property_offset(p, libfdt.QUIET_NOTFOUND)
    return out


def subnodes(f, node):
    c = f.first_subnode(node, libfdt.QUIET_NOTFOUND)
    while c >= 0:
        yield c
        c = f.next_subnode(c, libfdt.QUIET_NOTFOUND)


def main():
    src, dtbo_path, out = sys.argv[1:4]
    ovl = libfdt.Fdt(dtbo_entry(open(dtbo_path, "rb").read()))
    labels = [p.name for p in props(ovl, ovl.path_offset("/__fixups__"))]

    # Which fragment targets each label (fixup value "/fragment@N:target:0").
    for name, (path, allowed) in REAL_TARGETS.items():
        refs = ovl.getprop(ovl.path_offset("/__fixups__"), name).as_stringlist()
        for ref in refs:
            frag_path, prop, _ = ref.split(":")
            if prop != "target":
                sys.exit(f"label {name} is used as {prop}, not as a target; refusing")
            o = ovl.path_offset(frag_path + "/__overlay__")
            got = {p.name for p in props(ovl, o)}
            if got - allowed:
                sys.exit(f"fragment {frag_path} on {name} sets {sorted(got - allowed)}; "
                         f"only {sorted(allowed)} is allowed")
            if list(subnodes(ovl, o)):
                sys.exit(f"fragment {frag_path} on {name} adds subnodes; refusing")

    f = libfdt.Fdt(open(src, "rb").read())
    if f.path_offset("/__symbols__", libfdt.QUIET_NOTFOUND) >= 0:
        sys.exit("input already has __symbols__; compile it without -@")
    f.resize(len(f.as_bytearray()) + 16384 + 64 * len(labels))

    max_ph = 0
    stack = [0]
    while stack:
        n = stack.pop()
        ph = f.get_phandle(n)
        max_ph = max(max_ph, ph)
        stack.extend(subnodes(f, n))
    next_ph = max_ph + 1

    sink = f.add_subnode(0, SINK)
    f.setprop_str(sink, "status", "disabled")
    symbols = {}
    i = 0
    for label in labels:
        if label in REAL_TARGETS:
            path = REAL_TARGETS[label][0]
            node = f.path_offset(path)
            if f.get_phandle(node) == 0:
                f.setprop_u32(node, "phandle", next_ph)
                next_ph += 1
            symbols[label] = path
            continue
        sink = f.path_offset("/" + SINK)
        node = f.add_subnode(sink, f"s{i}")
        f.setprop_u32(node, "phandle", next_ph)
        next_ph += 1
        symbols[label] = f"/{SINK}/s{i}"
        i += 1

    sym = f.add_subnode(0, "__symbols__")
    for label, path in symbols.items():
        f.setprop_str(sym, label, path)
    f.pack()
    open(out, "wb").write(f.as_bytearray())
    print(f"{out}: {len(labels)} labels, {i} sink nodes, real: "
          f"{', '.join(k for k in REAL_TARGETS if k in symbols)}; {len(f.as_bytearray())} B")


if __name__ == "__main__":
    main()
