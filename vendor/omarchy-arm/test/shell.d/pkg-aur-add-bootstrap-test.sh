#!/bin/bash

# omarchy-pkg-aur-add builds yay first when no AUR helper is installed (the ARM
# install leaves it out), then installs through it.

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
echo "pacman $*" >>"$TEST_LOG"
[[ $1 == -Q && -f $TEST_DIR/installed-$2 ]]'
write_stub sudo '#!/bin/bash
echo "sudo $*" >>"$TEST_LOG"'
write_stub git '#!/bin/bash
echo "git $*" >>"$TEST_LOG"
mkdir -p "${@: -1}"'
write_stub makepkg '#!/bin/bash
echo "makepkg $*" >>"$TEST_LOG"
[[ ${TEST_MAKEPKG:-ok} == ok ]] || exit 1
cat >"$TEST_DIR/bin/yay" <<"Y"
#!/bin/bash
echo "yay $*" >>"$TEST_LOG"
for p in "$@"; do [[ $p == -* ]] || touch "$TEST_DIR/installed-$p"; done
Y
chmod +x "$TEST_DIR/bin/yay"'

# Only the stubs count: a host with a real yay on PATH must not look like one
# that already has it.
write_stub omarchy-cmd-missing '#!/bin/bash
for c in "$@"; do [[ -x $TEST_DIR/bin/$c ]] || exit 0; done; exit 1'
write_stub omarchy-cmd-present '#!/bin/bash
for c in "$@"; do [[ -x $TEST_DIR/bin/$c ]] || exit 1; done; exit 0'

run() {
  : >"$log"
  rm -f "$stub_bin/yay" "$test_tmp"/installed-*
  set +e
  env TEST_LOG="$log" TEST_DIR="$test_tmp" "$@" PATH="$stub_bin:$ROOT/bin:/usr/bin:/bin" \
    "$ROOT/bin/omarchy-pkg-aur-add" voxtype-bin >"$test_tmp/out" 2>"$test_tmp/err"
  status=$?
  set -e
  return "$status"
}

run || fail "aur add succeeds after building yay" "$(cat "$test_tmp/out" "$test_tmp/err" "$log")"
grep -Fx 'sudo pacman -S --needed --noconfirm base-devel git go' "$log" >/dev/null || fail "yay's build deps are installed" "$(cat "$log")"
grep -q '^git clone --depth 1 https://aur.archlinux.org/yay.git ' "$log" || fail "yay is cloned from the AUR" "$(cat "$log")"
grep -Fx 'makepkg -si --noconfirm' "$log" >/dev/null || fail "yay is built and installed" "$(cat "$log")"
grep -Fx 'yay -S --noconfirm --needed voxtype-bin' "$log" >/dev/null || fail "the package goes through the new yay" "$(cat "$log")"
pass "aur add bootstraps yay when it is missing"

run TEST_MAKEPKG=fail && fail "aur add fails when yay cannot be built"
grep -q '^yay ' "$log" && fail "nothing is installed without yay" "$(cat "$log")"
pass "aur add stops when the yay build fails"
