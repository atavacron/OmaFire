#!/usr/bin/env python3
"""Screen oracle: three landmark stripes (R left, G middle, B right) + a labelled frame.

The framebuffer is 1200x2000 portrait. On glass the picture is reported rotated (titlebar points
right) with the image sliced into vertical columns, so this pattern is built to answer three
questions at once:

  * how many times does each landmark stripe appear  -> horizontal wrap factor
  * are the stripes vertical or horizontal           -> scan direction / rotation
  * which corner is the labelled origin              -> mirroring

usage: oracle_stripes.py   (no args; reads COLUMNS/LINES from the terminal)
"""
import os, sys, time

cols = int(os.environ.get('COLUMNS') or 0) or 100
rows = int(os.environ.get('LINES') or 0) or 50
RESET = '\033[0m'


def bg(r, g, b, n):
    return '\033[48;2;%d;%d;%dm%s' % (r, g, b, ' ' * n)


W = max(2, cols // 12)          # landmark stripe width = 1/12 of the width
R = bg(255, 0, 0, W)
G = bg(0, 255, 0, W)
B = bg(0, 0, 255, W)
K = bg(0, 0, 0, 1)

gap_l = (cols - 3 * W) // 2
gap_r = cols - 3 * W - gap_l
stripe_row = R + bg(0, 0, 0, gap_l) + G + bg(0, 0, 0, gap_r) + B + RESET

out = []
out.append('\033[2J\033[H')
out.append('ORACLE-A origin=TOP-LEFT  cols=%d rows=%d  stripeW=%d' % (cols, rows, W))
out.append('RED=left  GREEN=middle  BLUE=right   (>>> points right)')
out.append(RESET)
for i in range(rows - 5):
    out.append(stripe_row)
out.append(RESET)
out.append('<<< points left   ORACLE-A end=BOTTOM-RIGHT')
sys.stdout.write('\n'.join(out))
sys.stdout.flush()
time.sleep(900)
