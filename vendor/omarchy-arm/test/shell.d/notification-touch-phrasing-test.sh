#!/bin/bash

set -euo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/base-test.sh"

# omarchy-notification-send rewords click and Super hints on a touch seat and leaves a desktop's
# text alone. A stub notify-send records what it was given.
TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT

mkdir -p "$TMPDIR/bin"
cat >"$TMPDIR/bin/notify-send" <<'STUB'
#!/bin/bash
printf '%s\n' "$@" > "$NOTIFY_OUT"
STUB
chmod +x "$TMPDIR/bin/notify-send"
export NOTIFY_OUT="$TMPDIR/out"
PATH="$TMPDIR/bin:$ROOT/bin:$PATH"

# The headline and description are the last two lines the stub records.
sent() {
  OMARCHY_NOTIFICATION_PHRASING=$1 omarchy-notification-send "$2" "$3" >/dev/null 2>&1
  tail -n 2 "$NOTIFY_OUT" | paste -sd '|'
}

[[ $(sent desktop "Screenshot taken" "Edit with Super + Alt + , (or click this)") == "Screenshot taken|Edit with Super + Alt + , (or click this)" ]] ||
  fail "a desktop sends the text as written"

[[ $(sent touch "Screenshot taken" "Edit with Super + Alt + , (or click this)") == "Screenshot taken|Tap to edit" ]] ||
  fail "touch rewords 'Edit with ... (or click this)' as 'Tap to edit', got $(sent touch "Screenshot taken" "Edit with Super + Alt + , (or click this)")"

[[ $(sent touch "Recording saved" "Open with Super + Alt + . (or click this)") == "Recording saved|Tap to open" ]] ||
  fail "touch rewords 'Open with ... (or click this)' as 'Tap to open'"

[[ $(sent touch "Click to update" "Run it now (or press Super + Alt + U).") == "Tap to update|Run it now." ]] ||
  fail "touch rewords a leading 'Click to' and drops a parenthesised Super hint, got $(sent touch "Click to update" "Run it now (or press Super + Alt + U).")"

# The stub prints the two-line body as two lines: the Super line between them is gone.
[[ $(sent touch "Welcome" $'First line.\nStart it with Super + Space\nLast line.') == "First line.|Last line." ]] ||
  fail "touch drops a body line that is only a Super hint, got $(sent touch "Welcome" $'First line.\nStart it with Super + Space\nLast line.')"

[[ $(sent touch "Plain" "Nothing to change here.") == "Plain|Nothing to change here." ]] ||
  fail "touch passes other text through"

pass "omarchy-notification-send uses touch phrasing on a touch seat only"
