#!/usr/bin/env python3
"""sunstone-touch - drive the tablet's UI with synthetic finger touches (testing aid).

Creates a virtual multitouch screen through /dev/uinput with the same axes as the real panel
(hid-over-i2c 0603:6E0C: X 0..1200, Y 0..2000, portrait), so touches take the same libinput ->
Hyprland path as a finger, including Hyprland's input:touchdevice:transform.

Coordinates are LOGICAL desktop coordinates (landscape, 1000x600 at scale 2: what grim -s 1
screenshots show; a "grim -s 0.5" shot is half that). Run as root (uinput). Steps run in order:

    sunstone-touch.py tap X Y [tap X Y ...] [sleep S] [hold X Y S] [swipe X1 Y1 X2 Y2 MS]
                      [mswipe N X1 Y1 X2 Y2 MS]   (N fingers, 60 apart across the motion)
                      [drag X1 Y1 X2 Y2 HOLD MS]  (press, hold HOLD s, then move)

MAPPING ("other" = the verified one) converts logical to panel coordinates, set by calibration
(tap a known bar widget and check that Hyprland reacted to the right one).
"""
import sys
import time

import evdev
from evdev import UInput, AbsInfo, ecodes as e

PANEL_W, PANEL_H = 1200, 2000      # raw panel axes (portrait)
LOG_W, LOG_H = 1000, 600           # logical desktop (landscape)
MAPPING = __import__("os").environ.get("SUNSTONE_TOUCH_MAP", "other")  # see to_panel()


def to_panel(x, y):
    """Logical landscape (x, y) -> raw portrait panel coordinates."""
    if MAPPING == "rot":
        px = (1 - y / LOG_H) * PANEL_W
        py = x / LOG_W * PANEL_H
    else:                          # the other 90-degree direction
        px = y / LOG_H * PANEL_W
        py = (1 - x / LOG_W) * PANEL_H
    return int(round(min(max(px, 0), PANEL_W))), int(round(min(max(py, 0), PANEL_H)))


def make_device():
    caps = {
        e.EV_KEY: [e.BTN_TOUCH],
        e.EV_ABS: [
            (e.ABS_X, AbsInfo(0, 0, PANEL_W, 0, 0, 9)),
            (e.ABS_Y, AbsInfo(0, 0, PANEL_H, 0, 0, 9)),
            (e.ABS_MT_SLOT, AbsInfo(0, 0, 9, 0, 0, 0)),
            (e.ABS_MT_TRACKING_ID, AbsInfo(0, 0, 65535, 0, 0, 0)),
            (e.ABS_MT_POSITION_X, AbsInfo(0, 0, PANEL_W, 0, 0, 9)),
            (e.ABS_MT_POSITION_Y, AbsInfo(0, 0, PANEL_H, 0, 0, 9)),
        ],
    }
    return UInput(caps, name="sunstone-touch (synthetic)", input_props=[e.INPUT_PROP_DIRECT])


class Finger:
    def __init__(self, ui):
        self.ui = ui
        self.tid = 100

    def down(self, x, y):
        px, py = to_panel(x, y)
        self.tid += 1
        w = self.ui.write
        w(e.EV_ABS, e.ABS_MT_SLOT, 0)
        w(e.EV_ABS, e.ABS_MT_TRACKING_ID, self.tid)
        w(e.EV_ABS, e.ABS_MT_POSITION_X, px)
        w(e.EV_ABS, e.ABS_MT_POSITION_Y, py)
        w(e.EV_KEY, e.BTN_TOUCH, 1)
        w(e.EV_ABS, e.ABS_X, px)
        w(e.EV_ABS, e.ABS_Y, py)
        self.ui.syn()

    def move(self, x, y):
        px, py = to_panel(x, y)
        w = self.ui.write
        w(e.EV_ABS, e.ABS_MT_SLOT, 0)
        w(e.EV_ABS, e.ABS_MT_POSITION_X, px)
        w(e.EV_ABS, e.ABS_MT_POSITION_Y, py)
        w(e.EV_ABS, e.ABS_X, px)
        w(e.EV_ABS, e.ABS_Y, py)
        self.ui.syn()

    def up(self):
        w = self.ui.write
        w(e.EV_ABS, e.ABS_MT_SLOT, 0)
        w(e.EV_ABS, e.ABS_MT_TRACKING_ID, -1)
        w(e.EV_KEY, e.BTN_TOUCH, 0)
        self.ui.syn()


def multi_swipe(ui, n, x1, y1, x2, y2, ms):
    """N fingers moving together; spread 60 logical px across the direction of motion."""
    horizontal = abs(x2 - x1) >= abs(y2 - y1)
    offs = [(k - (n - 1) / 2) * 60 for k in range(n)]
    def at(k, t):
        x = x1 + (x2 - x1) * t
        y = y1 + (y2 - y1) * t
        return (x, y + offs[k]) if horizontal else (x + offs[k], y)
    w = ui.write
    for k in range(n):
        px, py = to_panel(*at(k, 0))
        w(e.EV_ABS, e.ABS_MT_SLOT, k)
        w(e.EV_ABS, e.ABS_MT_TRACKING_ID, 200 + k)
        w(e.EV_ABS, e.ABS_MT_POSITION_X, px)
        w(e.EV_ABS, e.ABS_MT_POSITION_Y, py)
    w(e.EV_KEY, e.BTN_TOUCH, 1)
    ui.syn()
    steps = max(int(ms / 16), 2)
    for i in range(1, steps + 1):
        time.sleep(ms / 1000 / steps)
        for k in range(n):
            px, py = to_panel(*at(k, i / steps))
            w(e.EV_ABS, e.ABS_MT_SLOT, k)
            w(e.EV_ABS, e.ABS_MT_POSITION_X, px)
            w(e.EV_ABS, e.ABS_MT_POSITION_Y, py)
        ui.syn()
    for k in range(n):
        w(e.EV_ABS, e.ABS_MT_SLOT, k)
        w(e.EV_ABS, e.ABS_MT_TRACKING_ID, -1)
    w(e.EV_KEY, e.BTN_TOUCH, 0)
    ui.syn()


def main(argv):
    if not argv:
        print(__doc__)
        return 2
    ui = make_device()
    time.sleep(1.5)                # let libinput/Hyprland add the device
    f = Finger(ui)
    i = 0
    try:
        while i < len(argv):
            op = argv[i]
            if op == "tap":
                x, y = float(argv[i + 1]), float(argv[i + 2])
                f.down(x, y); time.sleep(0.06); f.up(); time.sleep(0.25)
                i += 3
            elif op == "hold":
                x, y, s = float(argv[i + 1]), float(argv[i + 2]), float(argv[i + 3])
                f.down(x, y); time.sleep(s); f.up(); time.sleep(0.25)
                i += 4
            elif op == "swipe":
                x1, y1, x2, y2, ms = (float(v) for v in argv[i + 1:i + 6])
                steps = max(int(ms / 16), 2)
                f.down(x1, y1)
                for k in range(1, steps + 1):
                    time.sleep(ms / 1000 / steps)
                    f.move(x1 + (x2 - x1) * k / steps, y1 + (y2 - y1) * k / steps)
                f.up(); time.sleep(0.25)
                i += 6
            elif op == "drag":
                x1, y1, x2, y2, hold, ms = (float(v) for v in argv[i + 1:i + 7])
                steps = max(int(ms / 16), 2)
                f.down(x1, y1)
                time.sleep(hold)
                for k in range(1, steps + 1):
                    time.sleep(ms / 1000 / steps)
                    f.move(x1 + (x2 - x1) * k / steps, y1 + (y2 - y1) * k / steps)
                f.up(); time.sleep(0.25)
                i += 7
            elif op == "mswipe":
                n = int(argv[i + 1])
                x1, y1, x2, y2, ms = (float(v) for v in argv[i + 2:i + 7])
                multi_swipe(ui, n, x1, y1, x2, y2, ms); time.sleep(0.25)
                i += 7
            elif op == "sleep":
                time.sleep(float(argv[i + 1]))
                i += 2
            else:
                print("unknown step:", op, file=sys.stderr)
                return 2
    finally:
        time.sleep(0.3)
        ui.close()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
