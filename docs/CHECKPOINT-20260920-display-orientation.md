# CHECKPOINT — 2026-09-20 — display path is CORRECT; the desktop needs a software 90° rotation

**Resume here.** Supersedes `CHECKPOINT-20260919-madctl-porch.md` for display state.
Device healthy as left: Arch on `/dev/ttyACM0` (`0525:a4a7`), no reboot this session,
**do not `reboot`/`poweroff` from the shell**.

## 0. The headline: there is no scanout rotation to fix

An arrow oracle painted straight into the scanned framebuffer (no modeset) shows:

| hold | arrow | meaning |
|---|---|---|
| tablet held **TALL / portrait** | points **UP** | framebuffer→glass is **unrotated** — the panel, our mode and our DSI path all agree |

The "content appears rotated 90°" that earlier checkpoints chased is **the viewing orientation**:
this panel is **portrait-native 1200x2000**, our mode is `1200x2000`, and the tablet's natural
hold (Fire UI) is **landscape** — so a portrait framebuffer is seen sideways in hand. Nothing in
the transport is rotated, and there is nothing to un-rotate at the panel.

Corollary: to get a landscape desktop (the orientation this device is used in), the content must be
rotated **in software** — a compositor output transform — or the panel must be addressed
transposed (MADCTL MV + a landscape mode). Nothing on the DSI/timing side needs undoing.

## 1. How that was measured (the tool that settled it)

`docs/lab/drm_fbarrow.py <fb_id>`: `GETFB` → `MAP_DUMB` → `mmap(PROT_WRITE)` writes a huge white
arrow (pointing **up in framebuffer space**), a letter F, ten 120 px bands with digits 1..9,0 and
corner blocks straight into a **live** framebuffer. The controller re-reads the buffer every frame,
so the glass updates with **no atomic commit and no modeset** — the cheapest oracle this project has
had. Two earlier, weaker oracles are recorded for reference: ten-band paint (`drm_fbpaint.py`) and
`/dev/fb0`/foot variants. **A stripe/band pattern is rotation-ambiguous — always ask about an arrow
or a letter.** Two "rotated" readings this session came from a loose band description plus the
user's landscape hold; the hold-controlled arrow test is what to trust.

## 2. Verified state this session

| item | value |
|---|---|
| loaded module | `/tmp/panel_pwr_nt36523b.ko` — workspace build; at session end sha `731ce729…`, srcversion `5F9B9AF78D781BA0CE6521F` |
| rootfs module (NOT loaded) | `/lib/modules/7.2.3-dirty/extra/panel_pwr_nt36523b.ko`, sha `33479f45…`, srcversion `3734F1837AE065A9D07E11F` — older; `modprobe` would load this one |
| load | `drm=1 seq=1 vdo_mode=0 dcs_tail=1 lanes=4 fmt=0 clock=168432 flags=0xc03`, `madctl=0x00 madctl_where=1` at the last reload |
| mode | `1200x2000 @60` clock 168432, h 1200/1240/1248/1276, v 2000/2026/2027/2200 — **the only mode the connector exposes** |
| panel prepare | ran at t=192/679/996/1671/4390/8729; a client modeset triggers it (that is how the DCS tail gets sent) |
| j606f porch port | **REVERTED** in source (L/R jitter) — the previous session never checkpointed that, hence the stale `…madctl-porch.md` |

### 2.1 `madctl` was a knob with a broken write path (fixed this session)

`panel_prepare()` writes the DCS tail as `0xff 10` → `0xfb 01` → **`0x36`** → `0x3a` → `0x2a/0x2b`,
i.e. MADCTL went out **inside a vendor page**, where `0x36` is not MADCTL — so the whole
2026-09-19 sweep (0x00…0xc0) could never have had an effect. Added `madctl_where`
(`0` = vendor page, old behaviour; `1` = standard page, before the page switch; `2` = after an
explicit `0xff 00` reset) plus a single `panel_tail_madctl()` helper. Verified on hardware:

```
dcs_tail: MADCTL 0x00 (standard page) -> 0
dcs_tail: page ff 10 -> 0
dcs_tail: page fb 01 -> 0
```

Result: **no visual change for either value** — which is now the expected answer, not a failure:
`madctl=0x00` (no change, as the panel was never transposed relative to the framebuffer) and
`madctl=0x20` (**MV = row/column exchange — also ignored**). So **this panel does not honour MADCTL
for scan direction at all**; that is fixed in the panel's own driving, not controllable from the DCS
channel. `madctl_where` stays as the correct fix for the broken write path (the knob is now real),
but the transposed-addressing route in §4 is **dead** — a landscape desktop can only come from a
software rotation on the compositor side.

### 2.2 DRM state is clean (so the compositor is not at fault either)

```
plane[37] plane-0  fb (labwc)  format=XR24 modifier=0x0 1200x2000 pitch=4800
          crtc-pos=1200x2000+0+0  src-pos=1200x2000  rotation=1 (rotate-0)
crtc[61]  enable=1 plane_mask=1 mode "1200x2000" 60 168432 1200 1240 1248 1276 2000 2026 2027 2200
```
No `rotation` property in our DTS or the vendor DT dump; no `panel orientation` property on the
connector. And the mediatek path **cannot** expose one as-is: `drm_connector_set_panel_orientation*()`
has callers only in amdgpu/i915/sysfb — nothing in `mediatek/` or `bridge/panel.c` consumes
`drm_panel->get_orientation` (`panel-novatek-nt36523.c:1209` reads the DT property, but nothing
propagates it to the connector). DT changes are also currently undeployable (fastboot/TWRP blocked).

## 3. Touch — controller enumerates but emits nothing (still the wall)

With the HID stack freshly reloaded (`modprobe i2c_hid; i2c_hid_of; hid_multitouch` — reload the
**core** too; client-only rebinds fail):

* `/dev/input/event0-2` exist (`hid-over-i2c 0603:6E0C` + 2× Stylus).
* `docs/lab/ctp_tapcheck.py 25` → **0 input events, CTP IRQ count frozen** for the whole window
  (user asked to tap). The IRQ line only exists while a driver claims it, so `mt-eint` counting
  requires `i2c_hid_of` bound (`ctp_irqwatch.py` watches it vanish on unbind).
* Raw 79-byte reads of the input register (`ctp_rawread.py`, `I2C_RDWR` on `/dev/i2c-0` addr 0x01)
  return 79 **zero** bytes bound or unbound — the register carries data only while a report is pending.
* When it did report (at probe) mainline dropped every report:
  `i2c_hid_get_input: incomplete report (79/768)` — `i2c-hid-core.c:561` rejects a device header
  (768) that disagrees with the descriptor's `wMaxInputLength` (79) and returns **without**
  calling `hid_input_report()`.

Net: two independent walls — controller not app-ready (no reports on touch), and mainline would
discard them anyway. The second is fixable in our tree (`I2C_HID_QUIRK_BAD_INPUT_SIZE` exists for
exactly this symptom; our `0603:6E0C` is not in `i2c_hid_quirks[]`), the first still needs vendor
CTP semantics.

## 4. Next (cost order)

1. **Get a landscape desktop with a compositor transform** (no flash, no kernel change):
   wlroots rotates an output whose panel orientation says so, or on explicit request. Check whether
   this labwc build exposes a transform (config/rc.xml, `wlr-randr` protocol) and, if not, whether
   our *module* can supply the orientation; `wlr-randr` is not installed and the device has no
   network, so a pushed static binary or a labwc config knob is the path. Verify with `grim`
   (the compositor's own buffer is checkable) plus one look at the glass.
2. **A landscape *framebuffer*** (transposed panel addressing) is **dead**: MADCTL 0x00 and 0x20 in
   the standard page both leave the picture unchanged — the panel ignores MADCTL scan-direction bits
   entirely, so a 2000x1200 stream cannot be made native. Do not re-run this.
3. **Touch**: add `{0x0603, 0x6E0C, I2C_HID_QUIRK_BAD_INPUT_SIZE}` to `i2c_hid_quirks[]`, rebuild
   `i2c-hid.ko`. Unverifiable until the controller reports — do not claim it as fixed before then.
4. Parked: `wlan0`, GPU PD count, boot-durable (no-`rmmod`) units, `p26` ext4 error count.

## 5. Tooling added (all `docs/lab/`, pushed to /tmp on the device)

`drm_fbarrow.py` (arrow oracle — the one that settles orientation), `drm_fbpaint.py` (bands),
`drm_fbdump.py` (read an fb back; **unreliable for the fbcon fb** — read white while the glass
showed the pattern), `ctp_rawread.py`, `ctp_irqwatch.py`, `ctp_tapcheck.py`, `oracle_bands.py`,
`oracle_run.sh`, `oracle_stripes.py`, `fb_oracle_digits.py`.
Notes: `foot` ignores `-w/-W/-F/-m` under both labwc and cage (grid stays 80x24) — prefer the DRM
paint path; `fetch-file.sh` is mode 600, run it as `bash docs/lab/fetch-file.sh`.
**The DRM card index is not stable**: reloading the panel module re-registers the DRM device and it
comes back as `card1` / `dri/1` (measured 2026-09-20), so the oracle tools resolve the mediatek node
via `/sys/kernel/debug/dri/*/name` instead of hardcoding `card0`/`dri/0`. After a panel reload it is
normal for `/dev/dri` to list only `cardN` and for `dri/0` to be gone.

## 5.1 Ad-hoc verification of this session's edits (2026-09-20)

No suite exists for this tree (out-of-tree kernel module + device-side python toolkit), so this was
run device-side with sentinel lines; **5/5 passed**:

| check | result |
|---|---|
| `drm_fbarrow.py` compiles | PASS |
| module on the device byte-identical to the host build (`731ce729…`) | PASS |
| `madctl_where` exposed by the running module | PASS |
| `drm_fbarrow.py auto` detects the same fb an independent debugfs read finds | PASS |
| `madctl_where=1` writes MADCTL **before** `page ff 10` | PASS |
| **regression** `madctl_where=0` still writes MADCTL **after** `page fb 01` | PASS |

Two further tool notes from doing it: `grim` can **block** (it hung against the card1 compositor and
needed a `^C` to unwedge the console), and the console wedges on any command with unbalanced quotes —
`python3 docs/lab/acm.py ctrlc` is the fix (a queued command then executes).

Second pass, after the resolver fix (drm tools resolve the mediatek node by driver name): **6/6
passed** — state file resolved as `dri/1`, `drm_fbdump.py` read the compositor's own fb 63 back
(`1200x2000 pitch=4800`, desktop background `242424`), `drm_fbarrow.py` painted fb 62, and
`drm_fbpaint.py`'s write read back as `LANDED`; the live scanout was untouched throughout
(`plane[37] fb` stayed 63). Paints in that pass deliberately targeted fb 62 (fbcon's), never the
scanned fb, so the desktop on glass was never disturbed.

## 6. Guardrails (unchanged)

* Fastboot/TWRP unreachable → no DT/boot/rootfs changes can be deployed this session; module
  changes go over the ACM console only.
* Never `rmmod` the panel module with a failed modeset outstanding; kill clients first.
* A panel reload leaves the CRTC off (`plane[37] crtc=(null) fb=0`) — re-set a mode
  (`modetest -s 36:1200x2000`) to run the DCS tail and light the glass again.
* HID reload order: `i2c_hid` → `i2c_hid_of` → `hid_multitouch`.

## 7. Resume order (this boot)

```
python3 docs/lab/acm.py send '<cmd>'                 # sole ttyGS0 console reader
modprobe sunstone_drm_gate
insmod /tmp/panel_pwr_nt36523b.ko drm=1 seq=1 vdo_mode=0 dcs_tail=1
modetest -s 36:1200x2000                             # modeset -> runs the DCS tail, lights glass
python3 /tmp/drm_fbarrow.py <fb_id>                  # fb_id from /sys/kernel/debug/dri/0/state plane[37]
```

`/tmp` is RAM: after any reboot re-push the module and the tools.
