# Kernel #19 — reproducible source

`k19-tree-vs-v7.2.3.patch` is the complete diff of the tree that built kernel #19 (the kernel in
p20/p21 since 2026-09-27) against Linux v7.2.3 (`58e7295cf`), including the three sunstone
drivers in `drivers/firmware/` and the board DTS. `k19.config` is its `.config`.

Verified 2026-10-08: rebuilt with

    git checkout v7.2.3 && git apply k19-tree-vs-v7.2.3.patch
    make O=BUILD ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- KBUILD_BUILD_VERSION=19 \
         KBUILD_BUILD_TIMESTAMP="Mon Sep 28 02:54:41 UTC 2026" KBUILD_BUILD_USER=user \
         KBUILD_BUILD_HOST=buildhost -j24 Image

every one of 4366 objects is byte-identical to the original #19 build except
`init/version.o` (#19's was a stale object with an empty build number/date in its banner,
32 bytes shorter, which shifts .rodata), `usr/initramfs_data.o` (timestamp) and `vmlinux.o`.
Toolchain: aarch64-linux-gnu-gcc 16.1.0, binutils 2.47.

The numbered patches in `linux/patches/` are the history; this file is the state.
