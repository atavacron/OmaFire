#!/bin/bash

set -euo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/base-test.sh"

require_command openssl
require_command perl

TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT

export HOME="$TMPDIR/home"
export XDG_STATE_HOME="$HOME/.local/state"
mkdir -p "$HOME"
PATH="$ROOT/bin:$PATH"

pin_file="$XDG_STATE_HOME/omarchy/lock-pin"
failures_file="$XDG_STATE_HOME/omarchy/lock-pin-failures"

# No PIN yet.
if omarchy-lock-pin status >/dev/null 2>&1; then
  fail "status exits nonzero with no PIN set"
fi
status=0
printf '1234' | omarchy-lock-pin verify >/dev/null 2>&1 || status=$?
(( status == 2 )) || fail "verify with no PIN exits 2, got $status"

# A PIN is four to twelve digits.
for bad in "123" "1234567890123" "12a4" "" "pass"; do
  status=0
  printf '%s' "$bad" | omarchy-lock-pin set 2>/dev/null || status=$?
  (( status == 4 )) || fail "set rejects '$bad' with exit 4, got $status"
  [[ ! -e $pin_file ]] || fail "a rejected PIN writes nothing"
done

# Set: hashed, private, length on the second line.
printf '2468' | omarchy-lock-pin set || fail "set accepts a four-digit PIN"
[[ -f $pin_file ]] || fail "set writes the PIN file"
[[ $(stat -c %a "$pin_file") == "600" ]] || fail "the PIN file is private (0600), got $(stat -c %a "$pin_file")"
[[ $(sed -n 1p "$pin_file") == '$6$'* ]] || fail "the PIN is stored as a sha512crypt hash"
! grep -q 2468 "$pin_file" || fail "the PIN itself is not in the file"
[[ $(omarchy-lock-pin status) == "4" ]] || fail "status prints the PIN's length"

# Verify: right, wrong, and the newline a terminal adds.
printf '2468' | omarchy-lock-pin verify || fail "verify accepts the right PIN"
printf '2468\n' | omarchy-lock-pin verify || fail "verify accepts the right PIN with a trailing newline"
status=0
printf '1111' | omarchy-lock-pin verify || status=$?
(( status == 1 )) || fail "verify rejects a wrong PIN with exit 1, got $status"
[[ -f $failures_file ]] || fail "a wrong PIN is counted"
printf '2468' | omarchy-lock-pin verify || fail "verify still accepts the right PIN after a wrong one"
[[ ! -e $failures_file ]] || fail "a right PIN clears the failure count"

# Five wrong in a row: locked out for 30 s, and the right PIN is refused meanwhile.
for _ in 1 2 3 4; do
  status=0
  printf '0000' | omarchy-lock-pin verify >/dev/null || status=$?
  (( status == 1 )) || fail "the first four wrong PINs exit 1, got $status"
done
status=0
left=$(printf '0000' | omarchy-lock-pin verify) || status=$?
(( status == 3 )) || fail "the fifth wrong PIN locks out with exit 3, got $status"
(( left >= 28 && left <= 30 )) || fail "the lockout prints the seconds left (about 30), got '$left'"
status=0
printf '2468' | omarchy-lock-pin verify >/dev/null || status=$?
(( status == 3 )) || fail "the right PIN is refused during the lockout, got $status"

# An expired lockout lets the right PIN through; a wrong one locks out for twice as long.
printf '5 %s\n' "$(( $(date +%s) - 31 ))" >"$failures_file"
status=0
left=$(printf '0000' | omarchy-lock-pin verify) || status=$?
(( status == 3 )) || fail "a wrong PIN after the lockout locks out again, got $status"
(( left >= 58 && left <= 60 )) || fail "the second lockout doubles to about 60 s, got '$left'"
printf '6 %s\n' "$(( $(date +%s) - 61 ))" >"$failures_file"
printf '2468' | omarchy-lock-pin verify || fail "the right PIN works once the lockout has passed"
[[ ! -e $failures_file ]] || fail "unlocking after a lockout clears the failures"

# Change and remove.
printf '135790' | omarchy-lock-pin set
[[ $(omarchy-lock-pin status) == "6" ]] || fail "set replaces the PIN and its length"
printf '135790' | omarchy-lock-pin verify || fail "the new PIN verifies"
omarchy-lock-pin remove
[[ ! -e $pin_file ]] || fail "remove deletes the PIN file"
if omarchy-lock-pin status >/dev/null 2>&1; then
  fail "status exits nonzero after remove"
fi

pass "omarchy-lock-pin sets, verifies, locks out and removes a lock-screen PIN"
