# Omarchy for the Amazon Fire Max 11

This puts Omarchy (Arch Linux ARM + Hyprland) on a Fire Max 11 ("sunstone") whose bootloader is
already unlocked. To get there from a stock tablet, root it and unlock it first: the README's
*Try it* prerequisites link Rortiz2's XDA threads (temp root, then unlock/TWRP/kaeru).

## What it changes

- **Erased:** everything in Fire OS's user data (apps, accounts, photos, downloads). Back up
  anything you want to keep first.
- **Written:** only two partitions, `boot` (the Omarchy kernel) and `userdata` (Omarchy itself).
- **Left alone:** Fire OS's system, the bootloader and everything else. Fire OS can be put back.

## What you need

- A Linux or macOS computer with Android's `fastboot`
  ([platform-tools](https://developer.android.com/tools/releases/platform-tools), version 34 or
  newer; or `android-tools` from your package manager). `boot-fastboot.sh` also needs Python 3
  with `pyserial` (`python-pyserial`).
- A USB cable, and the tablet charged above 50 %.
- About 15 GB free next to this folder (the files plus a backup).

## Install

1. Put the tablet in **fastboot mode**. From a running system (Omarchy, or the
   recovery shell), run `tools/boot-fastboot.sh` in the repo (or `./boot-fastboot.sh`
   beside this README in a release bundle): it sends the preloader
   the `FACTFACT` command during a reboot and the tablet comes up in kaeru
   fastboot (`product: sunstone`, `unlocked: yes`). **Do not use the volume
   keys**: on this unit Volume Down + Power boots *recovery* (a GrokOS stub shell),
   not fastboot.
2. Connect it to the computer.
3. In this folder run `./install.sh --dry-run` to check everything without writing.
4. Run `./install.sh`. It checks the files and the tablet, saves the tablet's
   current boot partition to `backup/` (**keep that file**), asks you to type
   `erase`, writes Omarchy and restarts.

The first start takes a minute or two. Log in as `alarm` (password `alarm`; root's is `root`) and
change both with `passwd`.

## Put Fire OS back

`./install.sh --restore-fireos` writes the **saved boot partition** back and erases
userdata. Note what that backup is: if Omarchy was already installed when you ran
`install.sh`, the backup is Omarchy's own boot image, and `--restore-fireos` refuses
it. Keep the `backup/` file saved on your **first** (Fire OS → Omarchy) run; that is
Fire OS's own boot image. Amazon's boot image is not redistributed with this repo, so
if that backup has been lost, `--restore-fireos` needs a Fire OS boot image you supply
yourself:

    ./install.sh --restore-fireos /path/to/your-fireos-boot.img

Fire OS then starts as after a factory reset.
