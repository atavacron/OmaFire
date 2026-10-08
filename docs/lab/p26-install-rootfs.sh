#!/bin/bash
# p26-install-rootfs.sh — install linux/rootfs (Arch Linux ARM + Omarchy) onto p26
# (userdata) via TWRP adb, then verify it on the device.
#
# SCOPE OF WRITES: /dev/block/mmcblk0p26 ONLY. This script never writes p3/p4 (tee1/tee2
# — the FBE key material), p5 (metadata), p20 (boot), p21 (recovery) or p25 (super).
# Fire OS stays restorable: p20+p25 are untouched, and
# backup/sunstone-20260910/userdata-p26-clean.raw (sha 0660f88c…) holds the original /data.
#
# Requires: device in TWRP (recovery) adb, and linux/dl/rootfs-p26.tar.gz built with
# --owner=0 --group=0 --numeric-owner (see the tar line in this repo).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ADB="$ROOT/tools/platform-tools/adb"
BB="$ROOT/linux/dl/busybox"
TAR="$ROOT/linux/dl/rootfs-p26.tar.gz"
PART=/dev/block/mmcblk0p26
EXPECT_SIZE=57560813568
MNT=/mnt/p26
WAIT_SECS="${WAIT_SECS:-900}"
LOG="$ROOT/docs/lab/p26-install-$(date +%Y%m%d-%H%M%S).log"

log() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }
sh_() { "$ADB" shell "$@" 2>&1 | tr -d '\r'; }

for f in "$BB" "$TAR"; do
  [[ -f $f ]] || { echo "missing $f" >&2; exit 1; }
done

log "=== p26-install-rootfs start ==="
log "tarball: $(stat -c %s "$TAR") bytes  sha256=$(sha256sum "$TAR" | cut -c1-16)"
log "busybox: $(stat -c %s "$BB") bytes"

# ---- 1. wait for TWRP adb ----
found=0
for i in $(seq 1 "$WAIT_SECS"); do
  st="$("$ADB" get-state 2>/dev/null | tr -d '\r')"
  if [ "$st" = "recovery" ]; then log "TWRP ADB at t=${i}s"; found=1; break; fi
  if [ "$st" = "device" ]; then
    log "FATAL: adb says 'device' — that is Fire OS, not TWRP. Refusing to write."
    log "       Boot recovery (Vol-Down+Power) first."
    exit 2
  fi
  (( i % 15 == 0 )) && log "t=${i}s waiting for TWRP (state=${st:-none})"
  sleep 1
done
(( found )) || { log "TIMEOUT: no TWRP adb after ${WAIT_SECS}s"; exit 1; }

# ---- 2. preflight: identity, size, and what is currently there ----
log "id: $(sh_ id | head -1)"
sz="$(sh_ "blockdev --getsize64 $PART" | head -1)"
log "p26 size: $sz (expect $EXPECT_SIZE)"
if [ "$sz" != "$EXPECT_SIZE" ]; then
  log "FATAL: p26 size mismatch — wrong partition? Refusing to format."
  exit 3
fi
log "current p26 superblock magic: $(sh_ "od -An -tx1 -j1080 -N2 $PART")"

# push the tool we control (TWRP's own tar is not guaranteed to restore ownership).
#
# NAME IT "busybox" EXACTLY. busybox only dispatches argv[1] as an applet when its own
# argv[0] basename is "busybox"; called as "/tmp/bb" it treats "bb" as the applet name
# and every invocation dies with "bb: applet not found" (cost a device round trip).
# Push to /tmp (tmpfs/RAM), NOT /data: /data IS p26, so anything staged there is
# destroyed by the format below.
BBDEV=/tmp/busybox
log "==> pushing busybox -> $BBDEV"
"$ADB" push "$BB" "$BBDEV" 2>&1 | tail -1 | tee -a "$LOG"
sh_ "chmod 0755 $BBDEV" >/dev/null
OUT="$(sh_ "$BBDEV echo BUSYBOX_OK" | tr -d '\r' | grep -c BUSYBOX_OK)"
[ "$OUT" = "1" ] || { log "FATAL: pushed busybox will not run"; exit 4; }
log "busybox runs on device: $(sh_ "$BBDEV tar --help" | head -1)"

# ---- 3. p26 filesystem: reuse TWRP's mount if it already has one, else format ----
#
# p26 is Fire OS userdata and can be backed two ways:
#   * Fire OS metadata encryption -> device-mapper (dm-2) on /data AND /sdcard. In that
#     state e2fsprogs mke2fs REFUSES the raw partition ("is apparently in use by the
#     system") because it probes with O_EXCL, and -F does NOT bypass that. Mounting it
#     fails EBUSY for the same reason. busybox mke2fs does no such probe, so it can
#     still format; the dm mapping also outlives an unmount, which is why unmounting
#     /data and /sdcard is necessary but not sufficient.
#   * a plain (non-FBE) filesystem -> TWRP mounts p26 DIRECTLY at /data with no dm layer,
#     which frees the raw partition completely.
# So when p26 is already mounted plainly, REUSE that mount. Unmounting and re-mounting the
# same filesystem read-write is a corruption risk for no benefit, and reformatting would
# throw away a perfectly good filesystem.
#
# Size note: an earlier remark in this repo claimed busybox mke2fs caps a filesystem at
# 16 GiB. That is WRONG for this binary — pointed at this 53.6 GB partition it plans
# 14052933 blocks (57.56 GB), and a same-size file checked out clean under dumpe2fs. The
# df assertion below is the real guard regardless of which tool formatted: the dangerous
# failure is a silently truncated filesystem, which only shows up midway through the
# extraction.

FORMAT="${FORMAT:-0}"
MNT=/mnt/p26
EXIST="$(sh_ "grep -E \"^$PART \" /proc/mounts | awk '{print \$2}' | head -1" | tr -d '\r')"
if [ -n "$EXIST" ] && [ "$FORMAT" != "1" ]; then
  MNT="$EXIST"
  log "==> p26 already mounted at $MNT (TWRP direct mount) — reusing, no format"
  log "    (pass FORMAT=1 to reformat; not needed, the filesystem is already full size)"
else
  log "==> unmounting every mount of the userdata mapping"
  UDM="$(sh_ "grep -E ' /(data|sdcard) ' /proc/mounts | awk '{print \$1}' | sort -u | tr '\n' ' '" | tr -d '\r')"
  log "userdata backing device(s): ${UDM:-none}"
  for mp in /sdcard /data /mnt/media_rw/* ; do
    sh_ "umount $mp 2>/dev/null; umount -l $mp 2>/dev/null; true" >/dev/null
  done
  for src in $UDM; do
    sh_ "umount $src 2>/dev/null; umount -l $src 2>/dev/null; true" >/dev/null
  done
  LEFT="$(sh_ "grep -cE ' /(data|sdcard) ' /proc/mounts" | tr -d '\r')"
  log "userdata mounts remaining: ${LEFT:-?} (expect 0)"
  if [ "${LEFT:-1}" != "0" ]; then
    log "FATAL: /data or /sdcard is still mounted — refusing to format a live filesystem."
    exit 11
  fi
  sh_ "sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null; sync; true" >/dev/null
  log "dropped page cache (avoids stale-cache reads through an old dm mapping)"

  # Prefer e2fsprogs (real ext4: extents + journal). The busybox fallback works even
  # while a dm mapping holds the device, but makes an ext2-layout fs with no journal
  # (TWRP then reports it as "ext2"). Both boot.
  if sh_ "mke2fs -t ext4 -F -L sunstone-root -m 1 $PART" >>"$LOG" 2>&1; then
    log "==> formatted with e2fsprogs mke2fs -t ext4 (extent + journal)"
  elif sh_ "$BBDEV mke2fs -F -L sunstone-root $PART" >>"$LOG" 2>&1; then
    log "==> formatted with busybox mke2fs (ext2 layout, no journal)"
  else
    log "FATAL: no formatter could claim $PART — see $LOG"; exit 12
  fi

  log "==> mounting $PART at $MNT"
  sh_ "mkdir -p $MNT; mount -t ext4 $PART $MNT" | tee -a "$LOG"
  if ! sh_ "grep -q ' $MNT ' /proc/mounts && echo MOUNTED" | grep -q MOUNTED; then
    log "FATAL: $PART did not mount at $MNT"; exit 5
  fi
fi

# blkid does not exist in TWRP, so read the ext4 superblock magic directly (0xEF53 at
# offset 1080, little-endian => bytes 53 ef). od is present. Checked whether we formatted
# or reused: it is cheap, and it is what proves the filesystem is really there.
MAGIC="$(sh_ "od -An -tx1 -j1080 -N2 $PART" | tr -d ' \r')"
log "p26 superblock magic: '$MAGIC' (expect 53ef)"
[ "$MAGIC" = "53ef" ] || { log "FATAL: p26 has no ext4 magic — not proceeding."; exit 7; }
log "mount in use: $(sh_ "grep ' $MNT ' /proc/mounts" | head -1)"

# ---- 4. extract ----
# Prove the filesystem can hold the rootfs BEFORE pushing 4.9 GB at it. The failure this
# guards is a truncated filesystem, which otherwise dies partway through on ENOSPC.
TOTAL_G="$(sh_ "df -k $MNT 2>/dev/null | tail -1 | awk '{print \$2}'" | tr -d '\r')"
log "p26 filesystem total: ${TOTAL_G} KiB ($(( ${TOTAL_G:-0} / 1024 / 1024 )) GiB)"
if [ "${TOTAL_G:-0}" -lt 20000000 ]; then
  log "FATAL: p26 filesystem is only $(( ${TOTAL_G:-0} / 1024 / 1024 )) GiB — too small."
  exit 10
fi

# tarball goes onto p26 itself: TWRP's /tmp is tmpfs (RAM, 3.78 GB total) and the
# tarball is 4.9 GB, so RAM staging is not merely unsafe, it is impossible.
log "==> pushing tarball -> $MNT/rootfs-p26.tar.gz"
"$ADB" push "$TAR" "$MNT/rootfs-p26.tar.gz" 2>&1 | tail -1 | tee -a "$LOG"

log "==> extracting (busybox tar restores uid/gid + modes as root)"
# default busybox-tar extract restores ownership; -o would DISABLE it (do not add -o)
sh_ "cd $MNT && $BBDEV tar -xzf rootfs-p26.tar.gz --numeric-owner" | tail -5 | tee -a "$LOG"
rc=$?
log "tar rc=$rc"

# ---- 5. verify on device ----
log "==> verifying"
# the marker is written by the host with an agent umask (mode 600); it is only ever read
# as root, but normalise it so the rootfs does not ship a surprising mode
sh_ "chmod 644 $MNT/etc/sunstone-rootfs 2>/dev/null; rm -f $MNT/rootfs-p26.tar.gz; sync"
V="$(sh_ "cat $MNT/etc/sunstone-rootfs 2>/dev/null | head -1")"
log "marker: ${V:-MISSING}"
log "ls /: $(sh_ "ls $MNT | tr '\n' ' '")"
log "count: $(sh_ "find $MNT -xdev 2>/dev/null | wc -l") entries"
log "init: $(sh_ "ls -l $MNT/sbin/init")"
log "setuid sanity: $(sh_ "ls -l $MNT/usr/bin/sudo $MNT/usr/bin/pkexec 2>/dev/null | tr '\n' ' '")"
log "du: $(sh_ "du -sh $MNT 2>/dev/null")"

# substring test, not an exact match: the marker contains an em-dash and stays readable
# if reworded later. What must hold is that the marker is OUR rootfs on THIS partition.
case "$V" in
  *"hosted on /dev/mmcblk0p26"*) : ;;
  *) log "FATAL: marker missing or wrong ($V) — extraction did not land correctly"; exit 8 ;;
esac
# the initramfs resolves the rootfs through this exact path; a missing symlink here
# means the handoff would fail after a reboot
if ! sh_ "test -L $MNT/sbin/init && test -x $MNT/usr/lib/systemd/systemd && echo OK" | grep -q OK; then
  log "FATAL: /sbin/init or systemd missing — the handoff would fail"; exit 9
fi
log "handoff target verified: /sbin/init -> systemd present and executable"

log "==> unmounting"
sh_ "umount $MNT" | tee -a "$LOG"
log "final: $(sh_ "grep -c $MNT /proc/mounts" | head -1) references to $MNT (expect 0)"
log "DONE rc=0 — now flash p20 with linux/boot-A-hybrid.img and reboot"
