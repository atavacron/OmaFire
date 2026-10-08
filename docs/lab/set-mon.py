#!/usr/bin/env python3
"""One-off: set the monitor block in a Hyprland lua config (rotate to landscape).

hyprctl keyword refuses to work on the non-legacy config parser that Hyprland 0.56
uses, so the only runtime lever is the config file + `hyprctl reload`.

usage: set-mon.py <hyprland.lua> [output] [mode] [transform]
"""
import re
import sys

path = sys.argv[1]
output = sys.argv[2] if len(sys.argv) > 2 else "DSI-1"
mode = sys.argv[3] if len(sys.argv) > 3 else "1200x2000"
transform = sys.argv[4] if len(sys.argv) > 4 else "1"

block = (
    "hl.monitor({\n"
    '    output   = "%s",\n'
    '    mode     = "%s",\n'
    '    position = "auto",\n'
    "    scale    = 1,\n"
    "    transform = %s,\n"
    "})" % (output, mode, transform)
)

src = open(path).read()
new, n = re.subn(r"hl\.monitor\(\{.*?\n\}\)", block, src, count=1, flags=re.S)
if not n:
    sys.exit("no hl.monitor({...}) block found in %s" % path)
open(path, "w").write(new)
print("rewrote monitor block in %s -> output=%s mode=%s transform=%s"
      % (path, output, mode, transform))
