#!/bin/sh
# Oracle client: run inside a compositor (cage or labwc) on wayland-0.
# Draws the ten labelled bands and holds the terminal open.
set -u
export XDG_RUNTIME_DIR=/tmp/xdg
export WAYLAND_DISPLAY=wayland-0
export LIBSEAT_BACKEND=seatd
size=$(stty size 2>/dev/null || echo "24 80")
export LINES=$(echo "$size" | cut -d' ' -f1)
export COLUMNS=$(echo "$size" | cut -d' ' -f2)
echo "oracle: grid ${COLUMNS}x${LINES} started $(date -Is)"
python3 /tmp/oracle_bands.py
