#!/bin/sh
# Non-interactive wrapper around GhostLock-5.10 root.sh steps.
# Does NOT exec an interactive su shell. Exits 0 when /data/local/tmp/ghostlock.proof contains ROOTED.
set -e

HERE=$(cd "$(dirname "$0")" && pwd)
GL="$HERE/GhostLock-5.10"
PRELOAD=${1:-}
TRIES=${2:-8}

if [ -z "$PRELOAD" ]; then
  if [ -f "$GL/bin/preload" ]; then
    PRELOAD="$GL/bin/preload"
  elif [ -f "$GL/build/sunstone/bin/preload" ]; then
    PRELOAD="$GL/build/sunstone/bin/preload"
  else
    echo "No preload binary. Build GhostLock first." >&2
    exit 1
  fi
fi

ADB=adb
LOG=/data/local/tmp/ghostlock.log

if ! "$ADB" get-state >/dev/null 2>&1; then
  echo "adb does not see a device" >&2
  exit 1
fi

for i in $(seq "$TRIES"); do
  echo "Attempt $i of $TRIES"
  "$ADB" reboot || true
  "$ADB" wait-for-device
  until [ "$("$ADB" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do
    sleep 2
  done
  sleep 3
  "$ADB" shell svc wifi disable >/dev/null 2>&1 || true

  "$ADB" push "$PRELOAD" /data/local/tmp/preload >/dev/null
  "$ADB" shell "chmod 755 /data/local/tmp/preload; rm -f /data/local/tmp/ghostlock.proof $LOG; nohup /data/local/tmp/preload >$LOG 2>&1 &"

  rooted=0
  for _ in $(seq 90); do
    sleep 2
    [ "$("$ADB" get-state 2>/dev/null)" = device ] || break
    if "$ADB" shell "cat /data/local/tmp/ghostlock.proof" 2>/dev/null | grep -q ROOTED; then
      rooted=1
      break
    fi
  done

  if [ "$rooted" = 1 ]; then
    echo "ROOTED"
    "$ADB" shell "cat /data/local/tmp/ghostlock.log" || true
    exit 0
  fi
  echo "Attempt $i failed"
  "$ADB" shell "cat /data/local/tmp/ghostlock.log" 2>/dev/null || true
done

echo "Failed after $TRIES attempts" >&2
exit 1
