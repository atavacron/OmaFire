# Reference review — `omacom/omarchy-mac` (seen 2026-09-20, branch `quattro`)

Repo: **"Omarchy 4 on Apple Silicon, alongside macOS: Asahi Alarm + Omarchy"** — Arch/ARM64 + Hyprland
(Aquamarine) + Quickshell, installed via the Asahi Alarm installer. MIT, 1798★, ~2050 files, pushed daily.
Inspected via the GitHub API + raw files (host has network; the tablet does not).

Verdict: **no display-transport, DSI, panel, rotation, touch-controller or GPU-less-compositor content** —
their stack assumes a working GL/Vulkan driver (Asahi AGX) and Hyprland, which this tablet explicitly lacks.
What *is* transferable is **boot-time enablement, state-recovery and verification methodology**.

## Worth adopting (highest value first)

### 1. "Don't re-set the mode" — a rule our units must implement
`bin/omarchy-brightness-display`: *"Skip the dispatch when every active display is already lit: a redundant
DPMS enable right after system resume forces another modeset, which blanks the panel for a beat."*
On our panel every prepare re-runs the 339-write DCS tail (dmesg t=192/679/996/1671/4390/8729), so a
redundant mode set = full panel re-init + blank. Any boot-durable unit must apply the mode **only if unset**.

### 2. Modeless-output recovery, polled (maps to our recurring dark glass)
`bin/omarchy-hyprland-monitor-modeless`: documents that a panel powered up at boot can answer with a partial
EDID carrying **no modes**, so the compositor brings it up 0×0 and the screen stays black — and *"nothing fires
an event for this state"*, so the caller must poll. Our equivalents have been `fb0/blank=4`, no client holding
a mode, hand-set modes via `modetest`. `default/systemd/user/omarchy-recover-internal-monitor.service` shows
the shape: oneshot, `ConditionPathExists=<state file>`, `Before=/WantedBy=graphical-session-pre.target`
(ours must be **system** units — modules and DRM come up before any session).

### 3. Hardware-quirk framework (`install/hardware/**` + `omarchy-apply-hardware`)
~40 one-quirk-per-script fixes, run by a driver (`install/hardware/all.sh`), e.g.
`apple/fix-asahi-hid-race.sh` (an init *race* fix — our post-reload `hid-generic`/`hid-multitouch` race is the
same class), `apple/fix-wifi-resume.sh`, `asus/fix-asus-ptl-display-backlight.sh`,
`fix-tuxedo-backlight.sh`. Our sunstone enablement (gpio_shared_proxy, panel module + load order, LP8556
backlight, CTP reset) currently exists as hand-run console commands; this is the shape to give it.

### 4. Backlight device resolution
`bin/omarchy-hw-display`: heuristic ladder over `/sys/class/backlight` that **explicitly excludes decoy
devices** (a Touch Bar backlight that never drives the panel) and prefers the panel's own. Relevant because our
backlight is an LP8556 bias IC behind our own module (brightness POR=0 was a real bug). Also note
`bin/omarchy-brightness-display` classifies internal displays as `^(eDP|LVDS|DSI)-` — our connector is
**DSI-1**, i.e. "internal" in their scheme.

### 5. Testing methodology (`docs/testing.md`, `agents/skills/acceptance-tests.md`)
- **"Assert the invariant, not the snapshot"** — pin the property a test is named for, not whole structures.
- **"Stub the world, run the real code"** — scratch `bin/` of logging stubs on `PATH`, run the real script,
  assert on the call log + written files. Applies directly to our `docs/lab/*.sh` console tooling.
- **Migrations: run twice to prove idempotence**, plus once against non-legacy state to prove it leaves user
  customization alone (`agents/skills/migrations.md`, `migrations/*.sh`, completion markers per user).
- **Compositor-dependent tests** (`require_compositor`): a skip is a pass; probe the *socket*, then query the
  compositor (retried) because *a dead compositor leaves its socket behind* — exactly what we hit today with a
  zombie `labwc` and a hanging `grim`; also `ulimit -c 0` so a drop-out doesn't leave core debris.
- CI: `.github/workflows/install-vm.yml` runs the installer **twice** on a disposable ARM64 runner
  (`ubuntu-24.04-arm`) inside `systemd-nspawn` sharing the ARM kernel. Adaptable idea: exercise our
  `linux/rootfs/` units in a container instead of only on the tablet (needs qemu binfmt for aarch64 on x86_64).

### 6. Visual verification with a human eye (`agents/skills/visual-verification.md`)
*"Creating an artifact is not sufficient"*; capture **reference and candidate states as separate images and
compare both**; inject input (`wtype`) to exercise interactive UI instead of manual-only checks; track PIDs and
**avoid broad process kills**. Our DRM-paint oracles should be run and judged as baseline/candidate *pairs* —
today's single loose band observation produced a wrong conclusion until an unambiguous arrow was used.

### 7. Migrations pattern for an already-installed system
`omarchy-migrate` + `migrations/*.sh` + per-user completion markers: idempotent one-time repair scripts for
state pacman can't own. Our p26 rootfs has units "staged but NOT installed" and no reconcile mechanism; this
is the pattern for applying enablement changes to an already-flashed rootfs without re-flashing.

### 8. Getting aarch64 binaries onto the tablet (no device network)
`docs/arm-package-sources.md` + `default/pacman/mirrorlist.asahi-alarm` + `fix-mirrors.sh` (aarch64-only guard)
document the Arch Linux ARM / Asahi package sources, and the fork publishes its own signed aarch64 Omarchy
packages (`omarchy-pkgs-aarch64` releases). Caveat: `build-packages.sh` builds **on aarch64 hardware**, it is
not a cross-compile recipe. Our route stays: download aarch64 packages on the **host** (which has internet),
extract, push the binaries over the ACM console — the same route that can deliver `wlr-randr` (compositor
transform) or `wtype` (input injection into the labwc session, which we currently cannot do with touch dead).

## Not useful here
- Zero hits for rotation/transform/orientation/panel/DSI/touch bring-up/kernel or DRM debugging.
- No labwc/cage/seatd/pixman/software-renderer path anywhere — Hyprland+Aqumarine only, and this project's rule
  is *do not pacman -S hyprland* (it cannot GLES here).
- Bootloader/`limine`, `force-igpu`, ASAHI mic/audio maps, Touch Bar, notch: Apple-hardware specific.
- Their repo/keyring is their own signing policy; nothing of ours should depend on it.
