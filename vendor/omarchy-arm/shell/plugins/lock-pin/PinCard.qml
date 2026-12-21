import QtQuick 6.11
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

// The Lock PIN card: sets, changes or removes the lock-screen PIN (omarchy-lock-pin) on its own
// number pad, so a tablet needs no terminal and no on-screen keyboard for it. Pin.qml puts it
// in an overlay; it is an Item on its own so it can be exercised without a compositor.
//
// Steps: "current" (only while a PIN is set) checks the PIN through the helper, then "new" and
// "confirm" take the new one twice, or in remove mode the helper forgets it. A hardware
// keyboard types too (digits, Backspace, Enter, Escape).
Item {
  id: root

  // "set" (set or change) or "remove".
  property string mode: "set"
  property bool hasPin: false
  property int pinLength: 0
  property string step: "new"
  property string entered: ""
  property string newPin: ""
  property string message: ""
  property bool busy: false
  // Wall-clock ms until which the helper refuses PINs.
  property double lockoutUntil: 0

  signal done(string result)

  readonly property int minLength: 4
  readonly property int maxLength: 12

  property color background: Color.menu.background
  property color foreground: Color.menu.text
  property color accent: Color.accent
  property string fontFamily: Style.font.menuFamily

  readonly property var titles: ({
    current: root.mode === "remove" ? "Step 1 of 1: your current PIN" : "Step 1 of 3: your current PIN",
    "new": root.hasPin ? "Step 2 of 3: choose a new PIN" : "Step 1 of 2: choose a PIN",
    confirm: root.hasPin ? "Step 3 of 3: the new PIN again" : "Step 2 of 2: the PIN again"
  })
  readonly property var hints: ({
    current: root.mode === "remove" ? "Enter the PIN you unlock with to remove it." : "Enter the PIN you unlock with before changing it.",
    "new": root.minLength + " to " + root.maxLength + " digits. It unlocks the screen; sudo and login keep your password.",
    confirm: "Enter the same digits once more to confirm."
  })
  readonly property string primaryLabel: root.step === "current" ? "Next" : root.step === "new" ? "Next" : "Set PIN"

  function start(modeName) {
    root.mode = modeName === "remove" ? "remove" : "set"
    root.entered = ""
    root.newPin = ""
    root.message = ""
    root.busy = false
    root.lockoutUntil = 0
    lockoutTimer.stop()
    statusProc.running = true
  }

  function applyStatus(hasPin, length) {
    root.hasPin = hasPin
    root.pinLength = length
    if (hasPin) {
      root.step = "current"
    } else if (root.mode === "remove") {
      root.done("none")
      return
    } else {
      root.step = "new"
    }
    keys.forceActiveFocus()
  }

  function digit(value) {
    if (root.busy) return
    if (root.entered.length >= root.maxLength) return
    root.message = ""
    root.entered += value
    // The pad submits by itself at a known length.
    if (root.step === "current" && root.pinLength > 0 && root.entered.length === root.pinLength) root.submit()
    else if (root.step === "confirm" && root.entered.length === root.newPin.length) root.submit()
  }

  function backspace() {
    if (root.busy) return
    root.entered = root.entered.slice(0, -1)
  }

  function submit() {
    if (root.busy) return
    var pin = root.entered
    if (root.step === "current") {
      if (pin.length === 0) return
      if (root.lockoutUntil > Date.now()) { root.showLockout(); return }
      root.busy = true
      verifyProc.secret = pin
      verifyProc.running = true
    } else if (root.step === "new") {
      if (pin.length < root.minLength) { root.message = "A PIN is at least " + root.minLength + " digits."; return }
      root.newPin = pin
      root.entered = ""
      root.step = "confirm"
      root.message = "Enter the " + (root.hasPin ? "new " : "") + "PIN again to confirm."
    } else if (root.step === "confirm") {
      if (pin !== root.newPin) {
        root.message = "The two PINs differ. Choose it again."
        root.entered = ""
        root.newPin = ""
        root.step = "new"
        return
      }
      root.busy = true
      setProc.secret = pin
      setProc.running = true
    }
  }

  function showLockout() {
    var left = Math.ceil((root.lockoutUntil - Date.now()) / 1000)
    if (left <= 0) { lockoutTimer.stop(); root.message = ""; return }
    root.message = "Too many wrong PINs. Try again in " + left + " s."
  }

  Timer {
    id: lockoutTimer
    interval: 1000
    repeat: true
    onTriggered: root.showLockout()
  }

  Process {
    id: statusProc
    command: ["omarchy-lock-pin", "status"]
    stdout: StdioCollector { id: statusOut; waitForEnd: true }
    onExited: function(exitCode) {
      var length = parseInt(String(statusOut.text || "").trim(), 10)
      root.applyStatus(exitCode === 0, isNaN(length) ? 0 : length)
    }
  }

  // PINs go over stdin, never argv.
  Process {
    id: verifyProc
    property string secret: ""
    command: ["omarchy-lock-pin", "verify"]
    stdinEnabled: true
    stdout: StdioCollector { id: verifyOut; waitForEnd: true }
    onStarted: { write(secret + "\n"); secret = "" }
    onExited: function(exitCode) {
      root.busy = false
      root.entered = ""
      if (exitCode === 0) {
        if (root.mode === "remove") {
          root.busy = true
          removeProc.running = true
        } else {
          root.step = "new"
          root.message = "That's right. Now choose the new PIN."
        }
      } else if (exitCode === 3) {
        var seconds = parseInt(String(verifyOut.text || "").trim(), 10)
        if (isNaN(seconds) || seconds < 1) seconds = 30
        root.lockoutUntil = Date.now() + seconds * 1000
        root.showLockout()
        lockoutTimer.start()
      } else if (exitCode === 2) {
        root.applyStatus(false, 0)
      } else {
        root.message = "Wrong PIN."
      }
    }
  }

  Process {
    id: setProc
    property string secret: ""
    command: ["omarchy-lock-pin", "set"]
    stdinEnabled: true
    stderr: StdioCollector { id: setErr; waitForEnd: true }
    onStarted: { write(secret + "\n"); secret = "" }
    onExited: function(exitCode) {
      root.busy = false
      root.entered = ""
      root.newPin = ""
      if (exitCode === 0) {
        root.done("set")
      } else {
        root.message = "Could not set the PIN: " + (String(setErr.text || "").trim() || "exit " + exitCode)
        root.step = "new"
      }
    }
  }

  Process {
    id: removeProc
    command: ["omarchy-lock-pin", "remove"]
    onExited: function(exitCode) {
      root.busy = false
      if (exitCode === 0) root.done("removed")
      else root.message = "Could not remove the PIN (exit " + exitCode + ")."
    }
  }

  // Hardware keyboard.
  Item {
    id: keys
    focus: true
    Keys.onPressed: function(event) {
      if (event.text.length === 1 && event.text >= "0" && event.text <= "9") root.digit(event.text)
      else if (event.key === Qt.Key_Backspace) root.backspace()
      else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) root.submit()
      else if (event.key === Qt.Key_Escape) root.done("cancelled")
      else return
      event.accepted = true
    }
  }

  BorderSurface {
    id: card
    anchors.fill: parent
    radius: Style.cornerRadius
    color: root.background
    borderSpec: Border.surfaceSpec("menu", "border", Color.menu.border, Math.max(1, Style.space(2)))
    padding: Style.space(20)

    // A tap on the card stays on the card (the overlay closes on a tap outside it).
    MouseArea {
      anchors.fill: parent
      onClicked: keys.forceActiveFocus()
    }

    Column {
      id: content
      anchors.fill: parent
      anchors.topMargin: card.contentTopInset
      anchors.rightMargin: card.contentRightInset
      anchors.bottomMargin: card.contentBottomInset
      anchors.leftMargin: card.contentLeftInset
      spacing: Style.space(10)

      // Title on the left, the buttons on the right.
      Item {
        width: parent.width
        height: Math.max(title.implicitHeight, buttons.height)

        Text {
          id: title
          objectName: "pinTitle"
          anchors.left: parent.left
          anchors.right: buttons.left
          anchors.rightMargin: Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          text: root.titles[root.step] || ""
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.heading
          elide: Text.ElideRight
        }

        Row {
          id: buttons
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(10)

          Button {
            text: "Cancel"
            bordered: true
            fontSize: Style.font.heading
            onClicked: root.done("cancelled")
          }
          Button {
            objectName: "pinPrimary"
            text: root.primaryLabel
            enabled: !root.busy
            selected: true
            bordered: true
            fontSize: Style.font.heading
            onClicked: root.submit()
          }
        }
      }

      // Two lines are kept for the hint or message whatever the step says, so the pad below
      // does not change size between steps.
      Text {
        objectName: "pinMessage"
        width: parent.width
        height: Math.round(Style.font.title * 1.35 * 2)
        maximumLineCount: 2
        elide: Text.ElideRight
        text: root.message !== "" ? root.message : (root.hints[root.step] || "")
        color: root.message !== "" ? root.accent : root.foreground
        opacity: root.message !== "" ? 1 : 0.8
        font.family: root.fontFamily
        font.pixelSize: Style.font.title
        wrapMode: Text.WordWrap
      }

      // The digits as dots.
      BorderSurface {
        id: field
        width: Math.min(Style.space(320), parent.width)
        height: Style.space(52)
        anchors.horizontalCenter: parent.horizontalCenter
        radius: Style.cornerRadius
        color: Color.lock.background
        borderSpec: Border.surfaceSpec("lock", "border-active", Color.lock.borderActive, 2, "border-alpha")

        Text {
          objectName: "pinDots"
          anchors.centerIn: parent
          text: "●".repeat(root.entered.length)
          color: Color.lock.text
          font.family: Style.font.family
          font.pixelSize: Math.round(Style.font.heading * 1.2)
          font.letterSpacing: Math.round(Style.font.heading * 0.19)
        }
      }

      NumberPad {
        id: pad
        objectName: "pinPad"
        anchors.horizontalCenter: parent.horizontalCenter
        enabled: !root.busy
        maxHeight: content.height - y
        onDigit: function(value) { root.digit(value) }
        onBackspace: root.backspace()
        onEnter: root.submit()
      }
    }
  }
}
