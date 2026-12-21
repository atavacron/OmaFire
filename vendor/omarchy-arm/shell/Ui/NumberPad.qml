import QtQuick 6.11
import qs.Commons

// Number pad for a PIN: the lock screen while one is set (omarchy-lock-pin) and the Lock PIN
// overlay that sets it. A tablet held in the hands types with a thumb, no keyboard. After
// omarchy-mobile's Keypad (github.com/derekross/omarchy-mobile, MIT); the digits go to the
// owner, which submits by itself at the PIN's length.
Item {
  id: root

  signal digit(string value)
  signal backspace()
  signal enter()

  // The tallest the pad may be: on a short screen the keys shrink to fit
  // rather than run under the field above them.
  property real maxHeight: Infinity

  // Four rows of keys and three gaps of 0.3 keys: 4.9 keys tall.
  readonly property int key: Math.round(Math.min(Style.space(84), (parent ? parent.width : 420) * 0.22, maxHeight / 4.9))
  readonly property int gap: Math.round(key * 0.3)
  readonly property var keys: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "back", "0", "enter"]
  readonly property var keySpec: Border.surfaceSpec("lock", "border-active", Color.lock.borderActive, 2, "border-alpha")

  implicitWidth: key * 3 + gap * 2
  implicitHeight: key * 4 + gap * 3
  width: implicitWidth
  height: implicitHeight
  opacity: enabled ? 1 : 0.5

  function press(value) {
    if (!root.enabled) return
    if (value === "back") root.backspace()
    else if (value === "enter") root.enter()
    else root.digit(value)
  }

  Grid {
    anchors.fill: parent
    columns: 3
    spacing: root.gap

    Repeater {
      model: root.keys

      delegate: BorderSurface {
        id: keyCap
        required property string modelData

        width: root.key
        height: root.key
        radius: Style.cornerRadius
        color: tap.pressed ? Color.lock.selection : Color.lock.background
        borderSpec: root.keySpec

        Text {
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: keyCap.modelData === "back" ? "⌫" : (keyCap.modelData === "enter" ? "⏎" : keyCap.modelData)
          color: Color.lock.text
          font.family: Style.font.family
          font.pixelSize: Math.round(root.key * 0.38)
        }

        TapHandler {
          id: tap
          enabled: root.enabled
          // Take the press for the key: with the default passive grab the tap also reached
          // whatever sat behind the pad (the Lock PIN overlay's close-on-tap-outside backdrop).
          gesturePolicy: TapHandler.ReleaseWithinBounds
          onTapped: root.press(keyCap.modelData)
        }
      }
    }
  }
}
