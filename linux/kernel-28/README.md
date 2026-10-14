# Kernel #28

#27 (`../kernel-27/`, patches 0001-0003, copied here) plus one driver patch, for the USB-C port:

- `0004-usb-typec-tcpci_rt1711h-re-read-CC-once-after-probe.patch`: the HUSB311 (TCPCI, driven by
  tcpci_rt1711h, `hynetek,husb311`) on a sink-only port. A sink-only port cannot toggle, so after
  TCPM's initial port reset only Rd is set and TCPM waits for a CC alert; with a source already
  attached at probe the CC lines do not change, the chip raises no alert, and the port stays
  unattached until a replug (seen in the lab on 2026-10-14). The driver now calls
  `tcpm_cc_change()` once 1.5 s after probe. The tree's earlier tcpci_rt1711h changes (fallbacks
  for the stock vendor node: polling without an IRQ, forced Rd without a connector) are unchanged
  and unused with our DT.
- `k28.config` = k27.config with `CONFIG_LOCALVERSION="-sunstone28"`.

Build: as `../kernel-27/README.md` with build28/stage28 and `--mtime="2026-10-14 00:00:00 UTC"`.
Image `k28-Image.gz` = `gzip -9n`. Modules tar `90e3612f2682…` → `linux-sunstone28-modules`
7.2.3-1 (same extra/ set as #27), installed on the tablet next to #27's.

Boot image **v2-AO** (`linux/dtb-out/boot-v2-AO-typec-k28-p20.img`, sha256 `d7ef14bb3d774f55…`,
4241 pages) = kernel #28 + initramfs-25 (p26 `nodelalloc`) + v2-AN's DT plus `&i2c4` (pins 63/64,
1 MHz) with `tcpc@4e` (HUSB311, ALERT GPIO0 level-low) and a sink-only, 5 V `usb-c-connector`
(self-powered, no port graph: ssusb0 stays a fixed peripheral). Built against `_k20/src` headers
(`KSRC=…/_k20/src`, for `dt-bindings/usb/pd.h`). LK check PASS; structural diff vs AN = exactly
the i2c4 pins, the bus and the TCPC. Staged as `/root/lab/boot-v2AO.img`.

**Flashed 2026-10-14, then rolled back to v2-AN.** Type-C worked from a cold boot (port0 attached
as a 5 V sink, orientation reverse, 3.0 A, no replug), but the USB gadget broke: `mtu3
112b1000.usb: clks of sts1 are not stable! … device enable failed -110` at 0.24 s, no UDC, no
ACM console; re-binding mtu3 failed the same way, also with the rt1711h driver unbound. #25/#27
never showed it. Suspect: the HUSB311's start-up or the PD hard resets leave the USB2 PHY in a
state that our kernel (which keeps LK's USB2 PHY setup) does not recover. Bisect on v2-AN with
`sunstone_tcpc_live` + an mtu3 unbind/bind before flashing anything with the TCPC again.

Lab result behind it (sunstone_tcpc_live, 2026-10-14): TCPM registers port0; after a replug it
attaches as a sink, orientation reverse (CC2), 3.0 A Rp from the source, no PD answer (two hard
resets, then SNK_READY); VBUS, charging and the ACM gadget unaffected.
