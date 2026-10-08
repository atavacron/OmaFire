# mt8188-amazon-sunstone.dts

Skeleton board file for the Fire Max 11 (sunstone). Copy into a mainline (or 6.14+) tree:

```
arch/arm64/boot/dts/mediatek/mt8188-amazon-sunstone.dts
```

Add to `arch/arm64/boot/dts/mediatek/Makefile`:

```
dtb-$(CONFIG_ARCH_MEDIATEK) += mt8188-amazon-sunstone.dtb
```

This file `#include`s `mt8188.dtsi` and `mt6359.dtsi`. It does **not** include `mt8188-geralt.dtsi` (Ciri Chromebook board: EC, Himax panel, DP, TPM).

**This unit (SUNSTONE-SERIAL):** Innolux NT36523B panel, Novatek I2C-HID `0x01` on i2c0, MT7902 on mmc2. GPIOs from live `/sys/firmware/devicetree`.

Panel compatible `amazon,sunstone-inx-nt36523b` is **not** in mainline yet. `panel-novatek-nt36523.c` is Xiaomi elish only. Expect a black screen until that driver grows this SKU.

Host build: `./linux/build-sunstone.sh Image` (see `linux/README.md`). Boot on device only with kaeru `fastboot boot` once upstream implements it. Never `flash boot` until a RAM-boot is boring.
