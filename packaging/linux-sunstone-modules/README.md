# linux-sunstone-modules

pacman packages for our kernels' module trees: `linux-sunstone23-modules` (kernel #23, p20 =
v2-Z) and `linux-sunstone22-modules` (kernel #22, the v2-Y/v2-X fallbacks).

Why: kernel-modules-hook's `linux-modules-cleanup.service` runs after every boot and deletes each
`/usr/lib/modules/<kver>` that no package owns, except the running kernel's. Hand-installed
trees disappeared one boot after switching kernels (checkpoint §37).

Inputs (not in git, `*.tar`): `modules-7.2.3-sunstone<N>-dirty.tar`, the staged tree from
`linux/kernel-<N>/README.md` (modules_install INSTALL_MOD_STRIP=1 + extra/panel_sunstone.ko and
extra/sunstone_battery.ko, strip --strip-debug). Host copies: ~/AI/_k20/.

| tar | sha256 | from |
|-----|--------|------|
| modules-7.2.3-sunstone29-dirty.tar | `f9f2bd007d98…` | build29 (#28, tcpci_rt1711h as a module) |
| modules-7.2.3-sunstone28-dirty.tar | `90e3612f2682…` | build28 (#27 + tcpci_rt1711h CC re-read, patch 0004) |
| modules-7.2.3-sunstone27-dirty.tar | `cab761d98752…` | build27 (#25 + OP-TEE REE clock control, patch 0003), extra/ + goodix_fp_tee |
| modules-7.2.3-sunstone25-dirty.tar | `936f801b0143…` (pkgrel 2; 1 was `c18a7bf1c288…`) | build25 (#24 + mtk-smi legacy SMC layout), 2: + vcodec extended VSI patch |
| modules-7.2.3-sunstone24-dirty.tar | `6a11aad709f0…` (pkgrel 7; 6 was `02aa0cfb4545…`) | build24 + bluetooth.fragment (btmtksdio), extra/ as before |
| modules-7.2.3-sunstone23-dirty.tar | `048a34a82c53…` (pkgrel 2; pkgrel 1 was `5da3975de1212…`) | build23, reproducible (kernel-23/README.md), + extra/mc3416.ko |
| modules-7.2.3-sunstone22-dirty.tar | `3ccf92077c07…` | build22 rebuilt from k22.config on 2026-10-11 (the original #22 staging was lost; same source and config, vermagic matches, Image not byte-identical to the shipped `d13c9131…`) |

Build and install on the tablet (native aarch64):

    cp PKGBUILD modules-*.tar ~/pkg/linux-sunstone-modules/ && cd ~/pkg/linux-sunstone-modules
    _build=23 makepkg -f && _build=22 makepkg -f
    sudo pacman -U linux-sunstone2{3,2}-modules-7.2.3-1-aarch64.pkg.tar.xz

The first install over hand-installed trees needs
`--overwrite '/usr/lib/modules/7.2.3-sunstone2N-dirty/*'`. depmod outputs are not packaged:
60-depmod.hook regenerates them on install (modules.order is shipped as its trigger) and deletes
them on removal. A new kernel #N gets its own package (`_build=N`, plus its hash in the PKGBUILD).
