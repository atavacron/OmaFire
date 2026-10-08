# CHECKPOINT — 2026-09-22 02:55 UTC — desktop proven; device flat, resume from off

> **RESUME HERE.** This file is *state + procedure*. The evidence behind it lives in
> `docs/CHECKPOINT-20260921-lines.md` — §8 (OEM device tree / thermal / `sunstone-wdt`) and
> §9 (the desktop bring-up, including the seatd and rotation discoveries).

## 0. State in one line

Both things we set out for were proven **on the glass** today — the row-lines fix (panel driven with the
vendor's own LCM variant #0) and a working **pixman labwc desktop**, rotated landscape. Then the battery
went flat: **the device is off**, its USB gadget had already dropped off the host, and everything we had
staged in the device's `/tmp` (tmpfs) — the panel `.ko`, `wlr-randr`, `labwc-try.sh`, screenshots — is
**gone**. Every one of those artifacts exists on the host; §3 lists them with shas.

## 1. Proven, and what proved it

| Claim | Check that proved it |
|---|---|
| Row lines were the **wrong vendor LCM variant** | driving `nt36523n_tg_inx` (index 0) removed them on the same comparison grating that still showed them; user: "Gone on the grey too" |
| Index 0 is now the **driver default** | module `2026-09-21.3`, srcversion `021A579B847051618C79848`, sha `a4f6d6f5…`; loaded with no extra args it reports `variant=nt36523n_tg_inx(0)` |
| The vendor's `msleep` init entries used to be replayed as junk DCS writes | `0x11`→100 ms, `0x29`→5 ms now executed; `init nt36523n_tg_inx: 341 writes, 0 failed, 105 ms settle` |
| A **desktop runs** on this device | `labwc -s foot` + `foot` alive, holding `/dev/dri/card0` (fuser `F...m`), `wayland-0` in `/tmp/xdg`; user saw it on the glass |
| The picture needs a **manual rotation** | kernel reports `panel orientation = 2 (Left Side Up)` on connector 36, wlroots left `Transform: normal`, glass came up sideways; `/tmp/wlr-randr --transform 90` → `Transform: 90` |
| The kernel boots the **OEM device tree, not ours** | `/proc/device-tree/model` = `MT8188JV/A`; node `lvts@1100b000` compatible `mediatek,mt8188-lvts`; no boot image contains a DTB at all |
| One CPU core is **burned from boot** | `[sunstone-wdt]` pid 126 ppid 2 at ~99% CPU — `for (;;) { sunstone_wdt_pet(); cpu_relax(); }` in `drivers/firmware/sunstone-led.c`, bound CPU1 |

## 2. Resume sequence

**0. Charge it, then find the console.** The device is off. Host: `ls -l /dev/ttyACM*` — the tablet is
`0525:a4a7` and was `/dev/ttyACM1` (the QinHeng dongle owns `ttyACM0`); after the gadget enumerates the
getty needs ~2 min. Do **not** `reboot`/`poweroff` from the shell (hangs shutdown).

**1. Re-push what the power loss wiped** (both are on the host):

```
bash docs/lab/push-file.sh docs/lab/aarch64/wlr-randr /tmp/wlr-randr 755
bash docs/lab/push-file.sh docs/lab/labwc-try.sh     /tmp/labwc-try.sh 755
```

**2. Make the panel fix persistent.** v3 only ever lived in the device's `/tmp`, so after the power loss the
device is back on whatever is installed in `/lib/modules/7.2.3-dirty/extra/`. This installs v3 there plus
the modprobe conf and the display unit (idempotent; `--rollback` removes all of it):

```
bash docs/lab/install-panel-pwr.sh
```

**3. Bring the card up with the LEDs still off** (dark = cheap; `pw_leden=0` keeps the LED string down
while the card appears):

```
modprobe sunstone_drm_gate
rmmod panel_pwr_nt36523b
insmod /lib/modules/7.2.3-dirty/extra/panel_pwr_nt36523b.ko drm=1 seq=1 variant=0 vdo_mode=1 dcs_tail=0 orientation=2 pw_leden=0
# expect: /dev/dri/card0 (no renderD), connector 36 DSI-1 connected, "panel orientation 2 -> 0",
#         init nt36523n_tg_inx 341 writes 0 failed, leden logical=0
```

**4. Start the session** (seatd is the part that bites: this shell's logind session has `SEAT="-"` and
this libseat has no `builtin` backend, so `LIBSEAT_BACKEND=seatd` + a running `seatd` is mandatory —
`labwc-try.sh` starts seatd itself):

```
sh /tmp/labwc-try.sh
XDG_RUNTIME_DIR=/tmp/xdg WAYLAND_DISPLAY=wayland-0 /tmp/wlr-randr --output DSI-1 --transform 90
```

**5. To light it up** (when the state above is verified and he wants to look): kill the session and seatd
first — a panel reload re-enumerates the card and a stale seatd gives `Broken pipe` on bind — then reload
the panel with `pw_leden=1` and repeat step 4.

## 3. Artifacts (all on the host; the device copies were tmpfs)

| Host path | What | Identity |
|---|---|---|
| `linux/sunstone-mods/panel_pwr_nt36523b/panel_pwr_nt36523b.ko` | panel driver, variant default 0 | `2026-09-21.3`, sha `a4f6d6f55b077e1f…` |
| `/tmp/panel_pwr_v3.ko`, `_v2.ko`, `_new.ko` | the three builds from tonight (host copies) | v3 = the deployed one |
| `docs/lab/aarch64/wlr-randr` | aarch64 wlr-randr 0.5.0 — the rotation knob | sha `ec49a13b65fd1765…` |
| `docs/lab/labwc-try.sh` | the compositor recipe (seatd + env + `labwc -s foot`) | 891 bytes |
| `linux/upstream/drivers/thermal/mediatek/lvts_thermal.ko` | LVTS build with the **vendor compatible** added | installed on the device over the in-tree path; OEM build kept as `.orig` **beside it on the device, persistent** |
| `linux/sunstone-overlays/lvts-compatible.{dts,dtbo}` | the runtime-overlay attempt | blocked: `CONFIG_OF_OVERLAY=y` but no `OF_CONFIGFS`, so no `/sys/kernel/config/device-tree` |
| `docs/lab/install-panel-pwr.sh` | persistent installer + `--rollback` | installs `extra/panel_pwr_nt36523b.ko`, conf, unit |
| `docs/CHECKPOINT-20260921-lines.md` | full evidence: §8 kernel-wholeness + wdt, §9 desktop | 27 KB |

## 4. Open, in the order worth doing

1. **Thermal still doesn't bind** — the patched `lvts_thermal.ko` is installed and loads, its alias list
   carries `of:N*T*Cmediatek,mt8188-lvts`, and the device still shows no `driver` link for
   `/sys/bus/platform/devices/1100b000.lvts` with nothing in dmesg. Next: `cat …/uevent` and check whether
   the platform device has an `of_node` at all (a NULL `of_node` explains a silent no-match), then
   `driver_override`. Cheap, no flash.
2. **Desktop persistence** — boot config `drm=1` plus a desktop unit cloned from `sunstone-kiosk.service`
   (late, timeout-bounded, after multi-user, gate in `ExecStartPre` ahead of the panel module, `wlr-randr
   --transform 90` in its autostart). sddm stays out of it: it is enabled but broken (`exec status=127`,
   missing library) and there is no network to fix that. Keep the boot config at `drm=0` until this is
   deliberate.
3. **The DT round — one rebuild + p20 reflash buys the most.** It can carry: the `sunstone-wdt`
   sleep/disarm fix (recovers a core and the heat — see the battery note below), `OF_CONFIGFS` (makes the
   overlay route work, which is the clean way to point mainline drivers at the OEM tree), and optionally
   our own DTB. This is what stands between the current device and thermal/GPU/battery/audio/wifi.

**Battery note for next time:** a lit screen plus the pegged `sunstone-wdt` core is the fastest drain this
tablet has on host USB. Run the desktop dark (`pw_leden=0`) by default, light it only to look, and treat
step 4.3 as the real fix.
