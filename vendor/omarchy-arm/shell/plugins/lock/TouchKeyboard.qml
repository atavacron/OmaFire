import QtQuick 6.11
import qs.Commons

// On-screen keyboard for the lock screen on a touchscreen. A session lock
// surface sits above every layer, so the desktop's own on-screen keyboard
// (squeekboard) can never show here; without this a tablet with no keyboard
// attached cannot be unlocked by password. LockView shows it after a finger
// tap and hides it again when a hardware key is typed.
Item {
  id: root

  property bool shifted: false
  property bool symbols: false

  readonly property int keyGap: 8
  readonly property int keyHeight: 52
  readonly property real keyWidth: Math.min(96, (width - keyGap * 9) / 10)

  signal typed(string text)
  signal backspace()
  signal accept()

  readonly property var letterRows: [
    ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
    ["a", "s", "d", "f", "g", "h", "j", "k", "l"],
    ["shift", "z", "x", "c", "v", "b", "n", "m", "backspace"],
    ["symbols", "space", "enter"]
  ]
  readonly property var symbolRows: [
    ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
    ["@", "#", "$", "%", "&", "*", "-", "+", "(", ")"],
    ["!", "\"", "'", ":", ";", "/", "?", "_", "backspace"],
    ["symbols", "space", "enter"]
  ]

  // Special keys take more than one letter's width so each row fills the same span.
  function keyUnits(key) {
    if (key === "space") return 5
    if (key === "shift" || key === "backspace" || key === "symbols" || key === "enter") return 1.5
    return 1
  }

  function label(key) {
    if (key === "shift") return "⇧"
    if (key === "backspace") return "⌫"
    if (key === "symbols") return root.symbols ? "ABC" : "?123"
    if (key === "enter") return "⏎"
    if (key === "space") return ""
    return root.shifted ? key.toUpperCase() : key
  }

  function press(key) {
    if (!root.enabled) return
    if (key === "shift") {
      root.shifted = !root.shifted
    } else if (key === "symbols") {
      root.symbols = !root.symbols
      root.shifted = false
    } else if (key === "backspace") {
      root.backspace()
    } else if (key === "enter") {
      root.accept()
    } else {
      root.typed(key === "space" ? " " : (root.shifted ? key.toUpperCase() : key))
      // Shift applies to one letter, as on a phone keyboard.
      root.shifted = false
    }
  }

  implicitHeight: keyHeight * 4 + keyGap * 3

  Column {
    anchors.horizontalCenter: parent.horizontalCenter
    spacing: root.keyGap

    Repeater {
      model: root.symbols ? root.symbolRows : root.letterRows

      Row {
        required property var modelData
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: root.keyGap

        Repeater {
          model: modelData

          Rectangle {
            id: key
            required property string modelData
            readonly property bool active: (modelData === "shift" && root.shifted) || tap.pressed

            width: root.keyWidth * root.keyUnits(modelData) + root.keyGap * (root.keyUnits(modelData) - 1)
            height: root.keyHeight
            radius: Style.cornerRadius
            color: key.active ? Color.lock.selection : Color.lock.background
            border.width: 1
            border.color: Color.lock.border
            opacity: root.enabled ? 1 : 0.5

            Text {
              anchors.centerIn: parent
              text: root.label(key.modelData)
              color: Color.lock.text
              font.family: Style.font.family
              font.pixelSize: Math.round(Style.font.heading * 1.1)
            }

            TapHandler {
              id: tap
              onTapped: root.press(key.modelData)
            }
          }
        }
      }
    }
  }
}
