#!/bin/bash

# The ARM install runs Omarchy out of a root-owned clone at /usr/share/omarchy,
# with no omarchy package: omarchy update pulls that clone and skips the x86
# package machinery (the [omarchy] repository's keyring, yay).

set -euo pipefail

source "$(dirname "$0")/base-test.sh"

test_tmp=$(mktemp -d)
trap 'rm -rf "$test_tmp"' EXIT

stub_bin="$test_tmp/bin"
log="$test_tmp/calls.log"
mkdir -p "$stub_bin"

write_stub() {
  cat >"$stub_bin/$1" <<<"$2"
  chmod +x "$stub_bin/$1"
}

write_stub pacman '#!/bin/bash
printf "pacman %s\n" "$*" >>"$TEST_LOG"
case "$1" in
  -Qq) [[ ${TEST_PACKAGE:-none} == "$2" ]]; exit $? ;;
  -Q)  [[ " ${TEST_INSTALLED:-} " == *" $2 "* ]]; exit $? ;;
  -Qem) exit 0 ;;
esac
exit 0'

write_stub sudo '#!/bin/bash
printf "sudo %s\n" "$*" >>"$TEST_LOG"
exit 0'

write_stub git '#!/bin/bash
printf "git %s\n" "$*" >>"$TEST_LOG"
[[ $1 == "-C" ]] || exit 1
shift 2
case "$1" in
  rev-parse)
    case "$2" in
      --is-inside-work-tree) [[ ${TEST_GIT_CHECKOUT:-yes} == yes ]] || exit 1; echo true ;;
      --abbrev-ref) echo origin/sunstone ;;
      *) exit 1 ;;
    esac ;;
  fetch) [[ ${TEST_GIT_FETCH:-ok} == ok ]] ;;
  rev-list) echo 0 ;;
  ls-remote) [[ -n ${TEST_REMOTE_HEAD:-} ]] || exit 1; printf "%s\trefs/heads/sunstone\n" "$TEST_REMOTE_HEAD" ;;
  merge-base) [[ ${TEST_REMOTE_KNOWN:-no} == yes ]] ;;
  *) exit 1 ;;
esac'

# omarchy-source-checkout wants a real .git beside the packaged path, so the
# tests model the ARM clone with a stand-in tree and point both paths at it.
clone="$test_tmp/root/usr/share/omarchy"
mkdir -p "$clone/.git"

# run COMMAND [VAR=value...]: the command's own arguments go through TEST_ARGS.
run() {
  local command="$1"
  shift
  : >"$log"
  set +e
  (
    export TEST_LOG="$log" "$@"
    PATH="$stub_bin:$ROOT/bin:$PATH" OMARCHY_PACKAGED_PATH="$clone" OMARCHY_PATH="$clone" "$ROOT/bin/$command" ${TEST_ARGS:-}
  ) >"$test_tmp/out" 2>"$test_tmp/err"
  status=$?
  set -e
  return "$status"
}

write_stub omarchy-cmd-missing '#!/bin/bash
for cmd in "$@"; do [[ $cmd == yay ]] && exit 0; done
command -v omarchy-cmd-missing >/dev/null; exit 1'

# omarchy-source-checkout
run omarchy-source-checkout TEST_PACKAGE=omarchy && fail "a package-backed install is not a source checkout"
pass "source checkout: package-backed /usr/share/omarchy is not one"

run omarchy-source-checkout TEST_PACKAGE=none TEST_GIT_CHECKOUT=no && fail "a plain copy is not a source checkout"
pass "source checkout: a copy without .git is not one"

run omarchy-source-checkout TEST_PACKAGE=none || fail "a package-less clone at /usr/share/omarchy is a source checkout" "$(cat "$test_tmp/err")"
[[ $(cat "$test_tmp/out") == "$clone" ]] || fail "source checkout prints its path" "$(cat "$test_tmp/out")"
pass "source checkout: the ARM clone at /usr/share/omarchy"

# omarchy-update-available: the user cannot fetch root's clone, so the remote head decides
run omarchy-update-available TEST_PACKAGE=none TEST_GIT_FETCH=fail TEST_REMOTE_HEAD=abcdef0123456789 TEST_REMOTE_KNOWN=no ||
  fail "a remote head the clone lacks is an update" "$(cat "$test_tmp/out" "$test_tmp/err")"
grep -Fx 'omarchy-dev-checkout new commits on origin/sunstone (abcdef01)' "$test_tmp/out" >/dev/null ||
  fail "update available names the remote head" "$(cat "$test_tmp/out")"
pass "update available: unknown remote head on an unfetchable clone"

run omarchy-update-available TEST_PACKAGE=none TEST_GIT_FETCH=fail TEST_REMOTE_HEAD=abcdef0123456789 TEST_REMOTE_KNOWN=yes &&
  fail "a remote head the clone contains is not an update"
grep -q '^Omarchy is up to date$' "$test_tmp/out" || fail "update available reports up to date" "$(cat "$test_tmp/out")"
pass "update available: remote head already in the clone"

run omarchy-update-available TEST_PACKAGE=none TEST_GIT_FETCH=fail && fail "an unreachable remote is not an update"
[[ ! -s $test_tmp/err ]] || fail "update available stays quiet when the remote is unreachable" "$(cat "$test_tmp/err")"
pass "update available: unreachable remote stays quiet"

# omarchy-update-keyring: no [omarchy] repository, Arch Linux ARM keyring
printf '[options]\n[core]\n[alarm]\n' >"$test_tmp/pacman.conf"
run omarchy-update-keyring OMARCHY_PACMAN_CONF="$test_tmp/pacman.conf" TEST_INSTALLED="archlinux-keyring archlinuxarm-keyring" ||
  fail "keyring update succeeds without the [omarchy] repository" "$(cat "$test_tmp/err")"
grep -q 'omarchy-keyring' "$log" && fail "keyring update leaves omarchy-keyring alone without its repository" "$(cat "$log")"
grep -Fx 'sudo pacman -Sy --noconfirm archlinux-keyring archlinuxarm-keyring' "$log" >/dev/null ||
  fail "keyring update refreshes both installed keyrings" "$(cat "$log")"
pass "keyring update: ARM repositories"

printf '[options]\n[omarchy]\nServer = x\n[core]\n' >"$test_tmp/pacman-x86.conf"
run omarchy-update-keyring OMARCHY_PACMAN_CONF="$test_tmp/pacman-x86.conf" TEST_INSTALLED="archlinux-keyring omarchy-keyring" ||
  fail "keyring update succeeds with the [omarchy] repository" "$(cat "$test_tmp/err")"
grep -q 'pacman-key --list-keys' "$log" || fail "keyring update still checks the Omarchy key with its repository" "$(cat "$log")"
grep -Fx 'sudo pacman -Sy --noconfirm archlinux-keyring' "$log" >/dev/null ||
  fail "keyring update refreshes archlinux-keyring alone on x86" "$(cat "$log")"
pass "keyring update: x86 path unchanged"

# omarchy-update-aur-pkgs: foreign packages without yay are not AUR updates
run omarchy-update-aur-pkgs || fail "AUR step succeeds without yay" "$(cat "$test_tmp/err")"
grep -q 'yay is not installed' "$test_tmp/out" || fail "AUR step says why it skipped" "$(cat "$test_tmp/out")"
pass "AUR update: skipped without yay"

# omarchy-channel-set refuses on aarch64
write_stub uname '#!/bin/bash
echo aarch64'
run omarchy-channel-set TEST_ARGS=stable && fail "channel-set refuses on aarch64"
grep -q 'aarch64' "$test_tmp/err" || fail "channel-set explains the refusal" "$(cat "$test_tmp/err")"
grep -q 'refresh-pacman\|pacman -S' "$log" && fail "channel-set touches nothing on aarch64" "$(cat "$log")"
pass "channel-set: refused on aarch64"

# omarchy-channel-current / omarchy-version on the clone
run omarchy-channel-current TEST_PACKAGE=none || fail "channel-current succeeds on the clone" "$(cat "$test_tmp/err")"
[[ $(cat "$test_tmp/out") == checkout ]] || fail "channel-current reports checkout" "$(cat "$test_tmp/out")"
pass "channel-current: checkout"
