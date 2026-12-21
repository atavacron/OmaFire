# image/ — reproducible rootfs definition for the shareable Fire Max 11 image

The target (see `docs/ROADMAP.md`): a flashable image another Fire Max 11 owner can apply to go
from stock Fire OS to Omarchy, booting unattended from power-off. This directory is the
**reproducible definition** of what goes on the root filesystem (p26); `docs/IMAGE.md` is the
build/flash procedure and design.

Historically p26 was hand-grown over months (interactive pacman + manual Omarchy clone), which is
not reproducible. These manifests pin exactly what the rootfs contains so it can be rebuilt from a
stock Arch Linux ARM aarch64 base.

| File | What |
|------|------|
| `packages.txt` | Repository packages (core/extra/alarm/aur) explicitly installed, 173 of them. |
| `packages-custom.txt` | Packages built from this repo's `packaging/` (ours, redistributable). |
| `packages-device-provided.txt` | Packages the image must NOT bundle (licensing); provided at first boot. |
| `omarchy.pin` | The vendored `vendor/omarchy-arm` snapshot (branch, upstream commit) copied into `/usr/share/omarchy`. |

The port's own files (systemd units, session scripts, configs) live in `linux/sunstone-rootfs/`
and are laid on top of the package set — that directory's README is the per-file source of truth.

Regenerate `packages.txt` from a reference tablet with:

    ssh sunstone "comm -23 <(pacman -Qqe | sort) <(pacman -Qqm | sort)"
