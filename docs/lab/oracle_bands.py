#!/usr/bin/env python3
"""Terminal oracle: ten full-height colour bands, each stamped with its index digit.

Correct scanout, top of screen = first line:
    bands  1 2 3 4 5 6 7 8 9 0   left -> right (vertical stripes, full height)
    'R' red marker on the TOP-LEFT, 'B' blue marker on the BOTTOM-RIGHT
    white rule along the top and bottom edges

On glass: read the digits left->right (or top->bottom) and report the sequence. Repeats, a different
order, missing digits, or horizontal bands all identify the scan fault quantitatively.

usage: oracle_bands.py     (needs COLUMNS/LINES from the terminal)
"""
import os, sys, time

cols = int(os.environ.get('COLUMNS') or 0) or 80
rows = int(os.environ.get('LINES') or 0) or 24
R = '\033[0m'
COLOURS = [(255, 0, 0), (255, 128, 0), (255, 255, 0), (0, 200, 0), (0, 255, 255),
           (0, 0, 255), (128, 0, 255), (255, 0, 255), (255, 255, 255), (128, 128, 128)]
DIGITS = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0']
bw = cols // len(COLOURS)
if bw < 3:
    bw = 3


def band(i, ch):
    r, g, b = COLOURS[i]
    cell = '\033[48;2;%d;%d;%dm\033[38;2;255,255,255m' % (r, g, b)
    body = ' ' * bw
    mid = body[:max(0, (bw - 1) // 2)] + ch + body[max(0, (bw - 1) // 2) + 1:]
    return cell + mid


def rowtext(chars):
    # chars: list of 10 single chars (or '' for blank)
    return ''.join(band(i, chars[i]) for i in range(len(COLOURS))) + R


out = ['\033[2J\033[H']
out.append('%s grid=%dx%d band=%d  ORACLE-B top-left=RED-R bottom-right=BLUE-B%s'
           % ('\033[48;2;255;255;255m\033[38;2;0;0;0m', cols, rows, bw, R))
out.append(rowtext(DIGITS))
blank = [' '] * len(COLOURS)
marked = list(blank)
marked[0] = 'R'
out.append(rowtext(marked))
for _ in range(max(0, rows - 6)):
    out.append(rowtext(DIGITS))
out.append(rowtext(marked))
marked2 = list(blank)
marked2[-1] = 'B'
out.append(rowtext(marked2))
out.append('%s  <<< left        ORACLE-B bottom-right=BLUE-B%s'
           % ('\033[48;2;255;255;255m\033[38;2;0;0;0m', R))
sys.stdout.write('\n'.join(out))
sys.stdout.flush()
time.sleep(900)
