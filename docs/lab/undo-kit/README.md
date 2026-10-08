# Undo kit — Fire Max 11 `SUNSTONE-SERIAL`

## Stock dumps (before unlock) — 2026-09-05 11:19

Read-only `dd` after GhostLock, Fire OS **8.3.3.5** (`RS8335.2972N`). Bootloader was still locked.

Do **not** flash `lk.img`, `tee*.img`, or `mmcblk0boot*` except with Rortiz2’s documented unbrick/downgrade steps.

| File | Size | SHA-256 |
|---|---|---|
| boot.img | 32 MiB | `6f24efa888523f8f46c45498d7daa950a473765ed6116afb2d853c7562a56681` |
| recovery.img | 48 MiB | `1a56490d674a6e20a2ff7ad6daa0086f6db4fd54a4da06ac446aaa1c4c5f81dd` |
| lk.img | 3 MiB | `07b84a2b1dbc379f11c6ba2bd98e6603a70a9e7e85d989c245eb49fc780b3d1f` |
| tee1.img | 5 MiB | `72ea8c037daf6bc8c5bf2dad62f22c8683b08ae68d82c951242c8db05aab3537` |
| tee2.img | 5 MiB | `72ea8c037daf6bc8c5bf2dad62f22c8683b08ae68d82c951242c8db05aab3537` |
| vendor_boot.img | 16 MiB | `01b3daa945e75e3d54ad9822f30fe807fee22c3be1bc6a828a7e1ee8ad18953b` |
| dtbo.img | 2 MiB | `fa904a75556964ca30628561499721ac8c83a5add453071dd9e9db7d6676ef7f` |
| vbmeta.img | 64 KiB | `a3de3dcd0654baf213991c0d22d41811db8f3ba40f3b20206b6c7cab9f441408` |
| mmcblk0boot0.bin | 4 MiB | `fa0e5b6f7454ed905f8d96768b3863a9956ace813ef2ee9c9d231070cd9b7e41` |
| mmcblk0boot1.bin | 4 MiB | `3813e712006968f2ccec4ecb19168fb87d5aebee057e1badf7594ba3f0852daf` |
| gpt-primary.bin | 17 KiB | `9674104e32e0d1951f102ea0a7efadab9c262bc468ddb1bcdd47067e3375480b` |
| mmcblk0-head-1MiB.bin | 1 MiB | `31e9d2227022b7af67f239caf6c3e2d05b1ed4efa4581192f00f74bf3362b43a` |

`tee1` and `tee2` hashes match (identical A/B TrustZone copies on this unit).

## `super` dump — 2026-09-05 23:21 (TWRP, post-unlock)

GhostLock `su` was gone in Fire OS. Read-only `adb exec-out dd` of `/dev/block/by-name/super` (`mmcblk0p25`) from TWRP. Size **4187594752** bytes (3.90 GiB). Trailing `dd` status bytes were truncated so the file matches `blockdev --getsize64`. LP metadata magic `gDla` at offset 4096.

This is the live super after unlock/TWRP, not a pre-unlock dump. Fire OS **8.3.3.5** was still on `boot`. `userdata` is still not dumped.

| File | Size | SHA-256 |
|---|---|---|
| super.img | 4187594752 | `297b7532921a0ffbaece906f9ffdc9e8e7213617c6034b28e392b3919a19ba90` |

## Post-unlock dumps — 2026-09-05 11:24

TWRP **3.7.1_12-0**, `verifiedbootstate=orange`. TWRP points `lk`/`tee*` at `/dev/null`; live images are `lk_real` / `tee*_real`.

| File | What | SHA-256 |
|---|---|---|
| recovery-twrp.img | live `recovery` after unlock | `bf83f32f13ef3cb496b0fa3d8fc2633beed59b626e002f94b82695f802786e5c` |
| twrp-from-zip.img | `twrp.img` from amonet zip (same hash) | `bf83f32f13ef3cb496b0fa3d8fc2633beed59b626e002f94b82695f802786e5c` |
| lk-kaeru.img | live `lk_real` (3 MiB partition) | `6e38919448322f964f8ea00a21df1bb624df3be7ebdacd868f16569d4e59e070` |
| sunstone-kaeru.bin | payload from zip (2.0 MiB, not padded) | `168151f9c089b4e12c2bddb0be42c63928da7e88e55f2a2bda20fa55aefb65d0` |

Zip SHA-256: `a37350c077e687dd40164aaa52508335459dfe4750a0444aba78d36772b0f0e4` (`amonet-sunstone-v1.0.0.zip`).

Images are gitignored. Checksums also in `SHA256SUMS`.
