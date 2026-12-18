# voxtype-bin

Push-to-talk voice dictation for Omarchy: hold F9 (or Super+Ctrl+X) and speak, and the
words land in the focused text field. This is the mic work of 2026-11-05 — the tablet's
first working use of its microphones.

**Not our package.** This is the AUR `voxtype-bin` PKGBUILD by Peter Jackson
(peteonrails), vendored unchanged at 1.1.1-1 with its `.install` hook, because
`image/build-rootfs.sh` installs `packaging/*` with `makepkg` and the AUR itself is not
a pacman repo the image's `pkgs` phase can install from. The upstream source is the
maintainer's GitHub releases (`source_aarch64`), pinned by sha256 in the PKGBUILD; the
package ships pre-built binaries (a CPU and an ONNX build, three OSD front-ends, an
audio bridge) — nothing here is built from source.

Upstream: https://voxtype.io · https://github.com/peteonrails/voxtype · MIT.

What a tablet gets from Omarchy without us: `omarchy-voxtype-install` (Omarchy's own
first-run invitation) installs this package and `wtype`, copies `default/voxtype/config.toml`
and runs `voxtype setup systemd`, which generates the user service. The image declares
the package so a rebuild has dictation without the invitation; the config and the service
are Omarchy's defaults (verified byte-identical on the tablet 2026-12-18), so nothing of
theirs is overlaid.

On the tablet the package was installed by `yay` on 2026-11-05 (the AUR helper is not in
the image and is not needed to build this).

Build: as any `packaging/<name>/` directory — `image/build-one-pkg.sh voxtype-bin`, or
natively on the tablet `makepkg -si` here.
