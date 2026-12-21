# libfprint-sunstone

ALARM's libfprint 1.94.100 plus `goodix-tee`, the driver for the fingerprint sensor in the
Fire Max 11's power key: a Goodix GF3626ZS1 whose SPI bus belongs to the secure world (the
Fire OS trusted application in OP-TEE enrols and matches; see `docs/FINGERPRINT.md`). The
match-on-device driver talks to that TA with libteec and follows the sensor's interrupt through
`/dev/goodix_fp`. The core learns to discover a udev device by its misc character device name
in the same patch (upstream only knows spidev and hidraw).

Installs in place of `libfprint` (`provides`, `conflicts`), so `fprintd` and `pam_fprintd` from
the ALARM repos work unchanged. It also ships:

- `/usr/share/libfprint/goodix-tee.ready`, which Omarchy's `omarchy-hw-fingerprint` waits for;
- a `fprintd.service` drop-in that lets the driver's per-swipe coaching lines reach the journal
  (the onboarding panel reads them).

Needs the Fire OS trusted applications (`packaging/fireos-optee-tas`) and `optee-client` 3.14.

Build on the tablet, in tmpfs as the guardrails ask:

    BUILDDIR=/tmp/mkpkg makepkg
    sudo pacman -U --ask 4 libfprint-sunstone-*.pkg.tar.zst

`--ask 4` accepts the replacement of a stock `libfprint` in the same transaction. The source
tarball is the upstream release archive, so no signature check is skipped by hand: compare its
sha256 in the PKGBUILD with the tag if in doubt.
