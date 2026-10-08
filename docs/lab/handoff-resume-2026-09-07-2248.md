# Resume — 2026-09-07 22:48

**Paused.** Device is **twrpacm**. Do not re-flash `237ab551…`.

Paste into a new session:

```
Fire Max 11 sunstone. Read docs/CHECKPOINT.md and ~/.grok/memory/forbidden.md.
Isolation is recovery-only; restore twrpacm after (linux/iso-ourkern-twrpkms.sh).
Do not flash lk/preloader/tee/vendor_boot/boot.
Do not re-flash 0007–0009, linuxrd, kmsrd, or SHA 6ed17b53 / 138b0573 / bb948592 / 237ab551 / 0b2d170a / ef871d3e.
ACM rebind: keep sys.usb.config=mtp,adb; sleep 1 after UDC none.
Do not guess UART pads.
Do not pacman -S hyprland. Do not add USB f4. Do not enable Fire OS Wi-Fi.
GSI — ask first.
Operator “proceed” means CHECKPOINT.md next unique (0032 host pack: dump kmsg after PD get_sync, before panfrost_clk_init).
Cache kmsg payload starts at offset 64 after SUNSTONE-KMSG.
USB-dark after skip-MFG4: power-hold, then restore twrpacm.
```

## Now

| | |
|---|---|
| Device | Fire Max 11 `sunstone` `SUNSTONE-SERIAL` — **twrpacm** `18d1:4ee2` usb **3-3** transport_id **112** |
| Recovery | `linux/boot-amazon510-twrpacm.img` SHA `8a3f830a…` |
| On-disk 7.2.3 | `linux/boot-ourkern-twrpkms.img` SHA `237ab551…` (**0031 flashed**; do not re-flash) |
| Last good kmsg | **0029** `docs/lab/cache-kmsg-2026-09-07-0029.txt` SHA `7c7310fb…` — core0/core1 powered; core2 `-110` |
| 0030/0031 kmsg | **same SHA** as 0029 — dump never landed |

## Next `proceed`

**0032 host pack** (TDD, docker-build, **no flash**): `sunstone_kmsg_dump_now()` after PD `get_sync`, **before** `panfrost_clk_init`. 0031 dumped too late (after clk/ioremap).

Then a later `proceed` = isolation. Expect USB-dark; power-hold; restore twrpacm; unique is a **new** cache SHA, not `7c7310fb…`.

Parked: defer Panfrost until USB; stop WDT pet if no gadget; ACM getty; Amazon 5.10 DRM steal.

Full file: `docs/CHECKPOINT.md`. Isolation log: `docs/lab/usb-watch-ourkern-twrpkms-2026-09-07-0031.log`.
