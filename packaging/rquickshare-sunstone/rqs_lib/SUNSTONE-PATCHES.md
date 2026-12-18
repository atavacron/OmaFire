rqs_lib here is rquickshare's core_lib (github.com/Martichou/rquickshare, GPL-3.0, LICENSE
beside this file) at revision 378d8ae, with one change for the sunstone tablet:

- src/hdl/mdns.rs: the mDNS SRV target is "<hostname>.local." instead of the bare hostname.
  Android 11's mdnsd (NsdService) resolves the service, then does getaddrinfo("sunstone.") for
  the target, which times out, and Quick Share never lists the receiver (OnePlus 7 Pro,
  2026-11-01). Pixels tolerate the bare name. Worth sending upstream.

- build.rs: the TypeScript bindings index step (./bindings, for the desktop app) is dropped.

The [[bin]] (core_bin) is dropped from Cargo.toml; nothing else is touched.
