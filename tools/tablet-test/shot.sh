#!/bin/bash
# shot.sh NAME - grab a screenshot at logical size (1000x600, = sunstone-touch coordinates) into the scratchpad.
SP=${SP:-/tmp/claude-1000/-home-user-AI-Fire-Tablet-Omarchy/<uuid>/scratchpad}
ssh sunstone 'XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-1 grim -s 1 /tmp/t.png' && scp -q sunstone:/tmp/t.png "$SP/$1.png" && echo "$SP/$1.png"
