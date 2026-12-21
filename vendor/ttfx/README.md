# ttfx (vendored aarch64 build)

Upstream [`omacom/ttfx`](https://github.com/omacom/ttfx) publishes only x86_64 binaries. This is
the static `aarch64-unknown-linux-musl` build of tag **v0.5.0** (commit `112ebb3`), used by
`packaging/ttfx/PKGBUILD` to build the Omarchy screensaver renderer for the tablet. MIT licence;
see `LICENSE` and `NOTICE`.

- Binary: `ttfx-0.5.0-aarch64-musl` (2,498,488 B, sha256
  `0576edc8489420bc39e92caee2eeb43350862ca4419b9d6f6d256238728be89e`)
- Built with `tools/build-ttfx-aarch64.sh` (Rust `--remap-path-prefix` so no build-host paths are
  embedded; stripped, statically linked against musl).
