# Omarchy for the Amazon Fire Max 11

This puts Omarchy (Arch Linux ARM + Hyprland) on a Fire Max 11 ("sunstone") whose bootloader is
already unlocked. To get there from a stock tablet, root it and unlock it first: the
README's "Start here" section links Rortiz2's threads (temp root, then unlock/TWRP/kaeru).

## What it changes

- **Erased:** everything in Fire OS's user data (apps, accounts, photos, downloads). Back up
  anything you want to keep first.
- **Written:** only two partitions, `boot` (the Omarchy kernel) and `userdata` (Omarchy itself).
- **Left alone:** Fire OS's system, the bootloader and everything else. Fire OS can be put back.

## What you need

- A Linux or macOS computer with Android's `fastboot`
  ([platform-tools](https://developer.android.com/tools/releases/platform-tools), version 34 or
  newer; or `android-tools` from your package manager).
- A USB cable, and the tablet charged above 50 %.
- About 15 GB free next to this folder (the files plus a backup).

## Install

1. Turn the tablet off. Hold **Volume Down** and press **Power** until the bootloader screen shows.
2. Connect it to the computer.
3. In this folder run `./install.sh --dry-run` to check everything without writing.
4. Run `./install.sh`. It checks the files and the tablet, saves the tablet's own boot partition to
   `backup/` (**keep that file**), asks you to type `erase`, writes Omarchy and restarts.

The first start takes a minute or two. Log in as `alarm` (password `alarm`; root's is `root`) and
change both with `passwd`.

## Put Fire OS back

Start the tablet in the bootloader as above and run `./install.sh --restore-fireos`. It writes the
saved boot partition back and erases userdata; Fire OS then starts as after a factory reset.
