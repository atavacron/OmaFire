# Kernel #20a

`k20a-tree-vs-v7.2.3.patch` = kernel #19's tree (`../kernel-19/`) plus two changes:

1. `drivers/firmware/Makefile`: `sunstone-led.o` is no longer built. It was early bring-up
   scaffolding: it disarmed TOPRGU and started `sunstone-wdt`, a kthread bound to CPU1 that
   spins `for (;;) { pet; cpu_relax(); }` for the whole uptime (measured 99.9 % of CPU1 on
   2026-10-08); it busy-waited ~14 s at every boot, pulled the LCM enable (GPIO25) low by raw
   MMIO, and re-probed g_serial (item 2). On our own DT, mtk-wdt binds and the watchdog core
   pets the running TOPRGU (WATCHDOG_HANDLE_BOOT_ENABLED=y); GPIO25 is held low by a DT
   gpio-hog instead.
2. `drivers/usb/gadget/legacy/serial.c`: `sunstone_gserial_reprobe()` never re-probes an
   already-registered g_serial. The second `usb_composite_probe()` wiped `driver.p` of the
   registered driver (struct copy of the template), the duplicate `driver_register()` failed,
   and `udevadm trigger` writing g_serial's uevent then oopsed in `kobject_uevent_env()`
   (NULL kobj) at ~16 s every boot, ending udev coldplug early (so e.g. lvts_thermal never
   autoloaded).

Built with `KBUILD_BUILD_VERSION=20`, same `.config` as #19 (`../kernel-19/k19.config`), so
`vermagic` is unchanged and #19's modules on the rootfs load as before. Image sha256
`c7a78c107d32a40e…`; gzip -9n for LK.
