# Checkpoint — 2026-12-19 20:47 UTC: autorotate stuck in portrait after a Hyprland config reload

Written 2026-12-19 20:47 UTC, parked ("create a checkpoint to resume later"). Every number
below was produced by running the command quoted beside it on this machine at write time;
nothing is remembered from an earlier session.

**Status: diagnosed, not fixed.** Nothing flashed. The lasting autorotate fix is the resume
step. Video decode and the cursor hide are parked/done around it — do not re-derive them.

## Where things are

| | |
| --- | --- |
| Project | `.` — private git (`origin` = Gitea). Overlay is `linux/sunstone-rootfs/`. Public rewrite lives in `~/AI/Fire-Tablet-Public/` and is not this tree. |
| HEAD | `5a511a1` (`hypr: hide the pointer on the tablet`) — `git rev-parse --short HEAD` |
| Tablet | SSH `<lan-ip>`, kernel `7.2.3-sunstone29-dirty`, hostname `alarm`, uptime 25 min at park (`uptime`; `ip -4 -o addr show wlan0`). Release still `da3c34a`. |
| SSH | `ssh -i ~/.ssh/sunstone_ed25519 -o HostName=<lan-ip> -o HostKeyAlias=<lan-ip> -o UserKnownHostsFile=/tmp/tablet_kh sunstone` then `bash -s` (login shell is zsh). `/tmp/tablet_kh` is tmpfs on the **host** — recreate if missing. |
| Sudo | tablet `alarm` password, typed by the owner on a TTY they own. Never stored. |
| Parked because | owner asked to resume later. Lasting autorotate fix was offered ("say go") and not authorised. |

## Next action (pick one)

**1. Lasting autorotate fix (the open item).** Re-apply `~/.config/sunstone/rotation-seen` after Hyprland finishes loading, and after `hyprctl reload`. Do **not** invert the mapping — it is correct (`left-up` → transform 1). Do **not** touch the iio-sensor-proxy shutdown drop-ins for this; they were not shown to invert orientation.

**2. Leave it.** Transform is 1 *right now* because this session ran `sunstone-autorotate set 1`. A reload or a second config pass can snap it back to 0. Owner can `sunstone-autorotate set 1` by hand.

`go` / `continue` / `proceed` on this park means **item 1 only**.

## Resume in 4 commands

```sh
# 0. host: known_hosts file (tmpfs). Recreate if missing.
ls -l /tmp/tablet_kh

# 1. readiness — tablet answers, compositor + sensor printed. Expect: ssh rc=0,
#    DSI-1 1200x2000, AccelerometerOrientation a quoted string, autorotate unlocked.
ssh -i ~/.ssh/sunstone_ed25519 -o BatchMode=yes -o ConnectTimeout=8 \
  -o HostName=<lan-ip> -o HostKeyAlias=<lan-ip> \
  -o UserKnownHostsFile=/tmp/tablet_kh sunstone bash -s <<'EOF'
export XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-1
export HYPRLAND_INSTANCE_SIGNATURE=$(ls /run/user/1000/hypr/ | head -1)
echo "ip=$(ip -4 -o addr show wlan0 | awk '{print $4}')"
echo "kernel=$(uname -r)"
hyprctl -j monitors | python3 -c 'import sys,json;m=json.load(sys.stdin)[0];print("monitor=%s %sx%s transform=%s scale=%s"%(m["name"],m["width"],m["height"],m["transform"],m["scale"]))'
echo "cursor_inactive=$(hyprctl getoption cursor:inactive_timeout | head -1) $(hyprctl getoption cursor:inactive_timeout | grep set:)"
echo "rot_status=$(sunstone-autorotate status)"
echo "rot_seen=$(cat ~/.config/sunstone/rotation-seen)"
echo "sensor=$(busctl --system get-property net.hadess.SensorProxy /net/hadess/SensorProxy net.hadess.SensorProxy AccelerometerOrientation)"
echo "gst=$(tr '\0' '\n' </proc/$(pgrep -n Hyprland)/environ | grep ^GST_PLUGIN_FEATURE_RANK=)"
echo "clapper_sink=$(grep -E '^exec ' /usr/local/bin/clapper)"
EOF

# 2. read this file, then linux/sunstone-rootfs/usr/local/bin/sunstone-autorotate
#    and the cursor block in linux/sunstone-rootfs/home/alarm/.config/hypr/sunstone-tablet.lua

# 3. if item 1: implement re-apply of rotation-seen after config load/reload, verify with
#    `hyprctl reload` then the readiness block (transform must match sensor, not snap to 0).
```

## Verified state at checkpoint

Re-read 2026-12-19 20:47 UTC over SSH. Commands in the readiness block above.

```
wlan0               <lan-ip>/24
kernel              7.2.3-sunstone29-dirty
uptime              25 min
DSI-1               1200x2000 transform=1 scale=2
cursor:inactive_timeout   float: 1.000000  set: true
cursor:hide_on_touch      bool: true       set: false   (Hyprland default, untouched)
sunstone-autorotate status     unlocked (no rotation-lock file)
rotation-seen              1
AccelerometerOrientation   s "left-up"
MC3416 raw                 x=15144 y=-432 z=5124   (+X ≈ 1 g)
iio-sensor-proxy           active, Type=simple, After includes user@1000.service
GST_PLUGIN_FEATURE_RANK    waylandsink:300,glimagesink:0   (in Hyprland pid 736 environ)
installed /usr/local/bin/clapper   1030 bytes, 15:25, STILL the old
                                   exec /usr/bin/clapper --video-sink=waylandsink "$@"
repo linux/sunstone-rootfs/usr/local/bin/clapper   1890 bytes, gtk4paintablesink pipeline
autorotate pids            835 (parent) + 1116 (pipe subshell) — one follower, not two
```

Transform was **0** when the owner reported landscape-physical / portrait-screen. This session
probed with `sunstone-autorotate set 1` (rc=0) and it became 1. That is a live correction, not
the lasting fix.

## Why it was parked

1. **Not an inverted mapping.** Sensor `left-up`, seen `1`, mapping in `sunstone-autorotate`
   (`normal→0`, `left-up→1`, `bottom-up→2`, `right-up→3`) is the intended one. Owner's physical
   landscape matched `left-up`. The compositor was simply at transform 0.
2. **Follower only applies on an orientation event.** Holding still produces none. After
   `hyprctl reload` (cursor hide, this session) `monitors.lua` re-applies
   `hl.monitor({ output = "", mode = "preferred", … })` with **no transform** → native portrait.
   Same class of bug on a fresh boot if autorotate applies before Hyprland's second config pass
   (hyprgrass). The second-pass race is **hypothesised, not proven this turn**; the reload reset
   **is** proven (`transform 0` after reload, sensor still `left-up`, no new event).
3. **Owner parked.** Lasting fix offered, not authorised. Video was already parked (`6ffa3d9`).

## Open question (this is what is tabled)

How should autorotate survive a Hyprland config load/reload?

- If **re-apply `rotation-seen` after config settles** (the offered fix): one hook, no mapping
  change, no iio drop-in change. `hyprctl reload` then readiness: transform matches sensor.
- If **put `transform = 1` in monitors.lua**: wrong — that freezes landscape and fights portrait.
- If **do nothing**: owner runs `sunstone-autorotate set 0|1|2|3` when it sticks.

Narrower options that survive regardless:

1. **Manual `sunstone-autorotate set 1`** — already proven this session, no overlay change.
2. **Do not invert axes / mount matrix** — identity matrix, readings agree with `left-up`.

## Binding rules

- Never invert the orientation map without a new measurement that `left-up` is the wrong
  landscape. It was not, today.
- Never type or store the tablet sudo password.
- `/tmp` on the tablet is tmpfs. Stage persistent files under `/home/alarm/`.
- `environment.d` is read by systemd --user at login, not SSH shells. Proof of GST env = Hyprland
  `/proc/<pid>/environ`.
- Do not give a host-absolute overlay path as a tablet `sudo install` source.
- Private repo visibility is not yours to change. Publish ≠ make public.
- Parking does not change what is running. Nothing was stopped or reverted while writing this.

## Closed this session — do not re-open

| item | status | evidence |
| --- | --- | --- |
| Cursor hide | **done** (`5a511a1`) | `hl.config({ cursor = { inactive_timeout = 1 } })` in overlay + live tablet; `hyprctl getoption` → `1.000000, set: true`. `hide_on_touch` / `no_hardware_cursors` still `set: false`. grim cannot see a hardware cursor (two shots diff 0) — on-glass confirm is by eye. `/tmp/hermes-verify-cursor.py` 12/12. |
| Video root cause | **pinned, parked** (`6ffa3d9`, details in `docs/CHECKPOINT-20261219-video-decode-regression.md`) | tiled `NV12_16L32S` → gstgl recurse → SEGV. Do not touch mtk-vcodec/SCP. |
| Video env drop-in | **live** | `GST_PLUGIN_FEATURE_RANK=waylandsink:300,glimagesink:0` in Hyprland environ after the owner's reboot. Fixes `autovideosink` players. |
| Clapper wrapper | **installed but stale vs repo** | tablet file still `--video-sink=waylandsink` (15:25, 1030 B). Repo is the I420 + `gtk4paintablesink` pipeline (`67f6236`). Flaky under rapid kill/relaunch; A/B vs `plugin-feature-ranks=v4l2slh264dec:0` never ran. Escape: `sudo rm /usr/local/bin/clapper`. |
| Rotation mapping | **correct** | do not "fix" by swapping 1↔3 or 0↔1. |
| Shutdown-hang overlay | **live, out of scope for this resume** | iio `Type=simple` + `After=user@1000`. Not shown to invert orientation this turn. |

## Deliberately NOT done

- Lasting autorotate re-apply after reload (the open item).
- Re-install of the repo Clapper wrapper over the live `waylandsink` one (needs tablet sudo).
- Clapper A/B (wrapper vs software-decode ranks).
- Hero-video publish; `run-rewrite.sh` for GitHub (`atavacron/OmaFire` still older).
- Upstream GStreamer/Mesa report.
- kaeru `oem off-mode-charge`.
- Transparent `HYPRCURSOR_THEME` (unnecessary if `inactive_timeout` is enough by eye).
- Any change to iio-sensor-proxy drop-ins, mount matrix, or `transform_of()`.

## Files to read on resume

| file | role |
| --- | --- |
| `docs/CHECKPOINT-20261219-autorotate-reload.md` | this file |
| `linux/sunstone-rootfs/usr/local/bin/sunstone-autorotate` | follower; `transform_of`, `apply` only on monitor-sensor lines, `set` bypasses the lock |
| `linux/sunstone-rootfs/home/alarm/.config/hypr/sunstone-tablet.lua` | `o.launch_on_start("sunstone-autorotate")` + cursor block (line 44) |
| tablet `~/.config/hypr/monitors.lua` | **not in the overlay.** Stock Omarchy: `hl.monitor({ output = "", mode = "preferred", … })` with no transform. Reload resets DSI-1 to 0. |
| `docs/CHECKPOINT-20261219-video-decode-regression.md` | video park; do not resume unless asked |
| `docs/CHECKPOINT-20261219-shutdown-hang.md` | iio `After=` / `Type=simple` — leave alone for this resume |
| `docs/CHECKPOINT.md` | index; this file is NEWEST |
| `HANDOFF.md` | one-screen pointer at this file |
| `CLAUDE.md` | canary + links |

## What this session touched on the tablet (and left running)

- Cursor lua installed + `hyprctl reload` (that reload is what reset transform to 0).
- `sunstone-autorotate set 1` (live correction; transform 1 at park).
- Video scratch cleaned earlier; `/usr/local/bin/clapper` **not** updated to the repo copy.
- Nothing stopped while writing this checkpoint.
