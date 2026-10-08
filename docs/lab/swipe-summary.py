#!/usr/bin/env python3
"""Summarise a ctp_tapcheck.py capture: net pointer motion, per gesture.

usage: swipe-summary.py <capture.log> [min-gap-seconds]

The captures interleave the raw CTP's absolute positions (on event0) with the
emulated pointer's REL_X/REL_Y (on event3). What matters for calibrating the rotation
is the *net* REL vector of each gesture, so gestures are split on gaps in the event
stream: a swipe is one burst, and the net vector of a burst says which way the pointer
actually went for that finger movement.
"""
import re
import sys

EV = re.compile(r'^\[[0-9.]+\] \S+ type=(\d+) code=(\d+) value=(-?\d+)')
REL_X, REL_Y, ABS_X, ABS_Y, DOWN = 0, 1, 0, 1, 272


def main():
    path = sys.argv[1]
    gap = float(sys.argv[2]) if len(sys.argv) > 2 else 0.35

    bursts = []          # [netX, netY, min_x, max_x, min_y, max_y, n, device]
    cur = None
    last_t = None

    for line in open(path, errors='replace'):
        m = EV.match(line.strip())
        if not m:
            continue
        typ, code, val = int(m.group(1)), int(m.group(2)), int(m.group(3))
        t = float(line.strip()[1:line.index(']')])
        dev = 'event3' if 'event3' in line else 'event0'

        if last_t is not None and t - last_t > gap and cur:
            bursts.append(cur)
            cur = None
        if cur is None:
            cur = {'x': 0, 'y': 0, 'minx': 10**9, 'maxx': -10**9,
                   'miny': 10**9, 'maxy': -10**9, 'n': 0, 'dev': dev, 't': t}
        last_t = t
        cur['n'] += 1

        if typ == 2 and code == REL_X:
            cur['x'] += val
        elif typ == 2 and code == REL_Y:
            cur['y'] += val
        elif typ == 3 and code == ABS_X and dev == 'event0':
            cur['minx'] = min(cur['minx'], val)
            cur['maxx'] = max(cur['maxx'], val)
        elif typ == 3 and code == ABS_Y and dev == 'event0':
            cur['miny'] = min(cur['miny'], val)
            cur['maxy'] = max(cur['maxy'], val)
    if cur:
        bursts.append(cur)

    print("%-8s %6s %8s %8s   %-18s %s" % ("dev", "n", "netREL_X", "netREL_Y",
                                           "panel X range", "panel Y range"))
    for b in bursts:
        if b['n'] < 5:
            continue
        xs = "%d..%d" % (b['minx'], b['maxx']) if b['minx'] < 10**9 else "-"
        ys = "%d..%d" % (b['miny'], b['maxy']) if b['miny'] < 10**9 else "-"
        print("%-8s %6d %8d %8d   %-18s %s" % (b['dev'], b['n'], b['x'], b['y'], xs, ys))


main()
