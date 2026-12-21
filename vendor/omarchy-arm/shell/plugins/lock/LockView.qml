import QtQuick 6.11
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

Item {
  id: root

  property string backgroundPath: ""
  property int backgroundVersion: 0
  property bool fingerprintConfigured: false
  property bool authenticatingPassword: false
  property string failureMessage: ""
  property int failedAttempts: 0
  property bool inputEnabled: true
  property bool loadBackground: true
  property string passwordText: ""
  property bool syncingPasswordText: false
  // Shown after a finger tap (TouchKeyboard.qml); a hardware key hides it again.
  property bool touchKeyboardVisible: false
  // A system on-screen keyboard is drawn above the lock (the compositor lets its layer through,
  // e.g. squeekboard with Hyprland's above_lock layer rule) and replaces the keypad, or a tap
  // would show both: ~/.local/state/omarchy/toggles/lock-system-osk says so.
  property bool systemKeyboard: false
  // A PIN is set (omarchy-lock-pin): the lock starts on a number pad and submits by itself
  // once pinLength digits are in. "ABC" in the field swaps to the password and keyboard, "123"
  // back, so the password always stays reachable.
  property bool pinConfigured: false
  property int pinLength: 0
  // The glance (clock, date, battery, newest notifications) over the lock on a touch device
  // (one with a PIN): the Service shows it whenever the lock is taken or the screen lights,
  // and a swipe up or a key moves on to the pad.
  property bool glanceShown: false
  property var glanceRows: []
  readonly property bool glanceActive: pinConfigured && glanceShown
  property bool switchedInput: false
  readonly property bool padShown: pinConfigured && !switchedInput
  readonly property bool keypadShown: touchKeyboardVisible && !systemKeyboard && !padShown
  readonly property int padBottomMargin: Math.round(height * 0.08)

  FileView {
    path: Quickshell.env("HOME") + "/.local/state/omarchy/toggles/lock-system-osk"
    watchChanges: true
    printErrors: false
    onLoaded: root.systemKeyboard = true
    onLoadFailed: root.systemKeyboard = false
    onFileChanged: reload()
  }

  // Bring the system keyboard up on a tap: the field asks for it only when it first takes
  // focus, and something may have put it away since (the desktop's own keyboard handling, a
  // lock taken from the screensaver), so a tap must be able to call it back.
  Process {
    id: systemKeyboardShow
    command: ["busctl", "--user", "call", "sm.puri.OSK0", "/sm/puri/OSK0", "sm.puri.OSK0", "SetVisible", "b", "true"]
  }

  readonly property string placeholderText: padShown ? "Enter PIN" : "Enter Password"
  readonly property int fieldWidth: 381
  readonly property int fieldHeight: 67
  readonly property int outlineThickness: 3
  readonly property int fieldFontSize: Math.round(Style.font.heading * 1.125)
  readonly property int passwordDotFontSize: Math.round(Style.font.heading * 1.33)
  readonly property int passwordDotLetterSpacing: Math.round(Style.font.heading * 0.19)
  // Space to keep clear on each side of the field for the fingerprint icon
  // (icon width plus a gap) so the centered dots never run under it.
  readonly property real fingerprintReserve: fingerprintConfigured ? Math.round(fingerprintIcon.implicitWidth + 12) : 0
  readonly property real inputSwitchReserve: pinConfigured ? Math.round(inputSwitch.implicitWidth + 12) : 0
  readonly property real fieldSideReserve: Math.max(fingerprintReserve, inputSwitchReserve)
  // Shrink the dots to fit once the password outgrows the field, so every
  // keystroke stays visible — otherwise long passwords clip with no feedback.
  readonly property real passwordDotScale: dotMetrics.advanceWidth > 0
    ? Math.min(1, (passwordInput.width - 4) / dotMetrics.advanceWidth)
    : 1
  readonly property bool showPasswordCursor: inputEnabled && !authenticatingPassword && failureMessage.length === 0
  readonly property bool errorState: failureMessage.length > 0
  readonly property var inputBorderSpec: errorState
    ? Border.surfaceSpec("lock", "border-error", Color.lock.borderError, root.outlineThickness, "border-alpha")
    : Border.surfaceSpec("lock", "border-active", Color.lock.borderActive, root.outlineThickness, "border-alpha")

  signal submitPassword(string password)
  signal submitPin(string pin)
  signal glanceDismissRequested()
  signal passwordTextEdited(string password)
  signal clearFailureRequested()
  signal wakeRequested()

  // Cache-busts the lock background by appending `?v=`. Adding a query
  // string keeps Image's loader happy while forcing it to reload when the
  // user picks a new background mid-session.
  function fileUrl(path) {
    if (!path) return ""
    var encoded = String(path).split("/").map(encodeURIComponent).join("/")
    return "file://" + encoded + "?v=" + backgroundVersion
  }

  function forcePasswordFocus() {
    if (padShown) keypadKeys.forceActiveFocus()
    else passwordInput.forceActiveFocus()
  }

  function submitCurrentPin() {
    var submitted = passwordText
    passwordTextEdited("")
    if (submitted.length > 0) submitPin(submitted)
  }

  function enterPinDigit(value) {
    var next = passwordText + value
    editPassword(next)
    if (pinLength > 0 && next.length >= pinLength) submitCurrentPin()
  }

  // ABC / 123: the password field and keyboard, or the number pad.
  function switchInput() {
    switchedInput = !switchedInput
    passwordTextEdited("")
    wakeRequested()
    if (!padShown) {
      touchKeyboardVisible = true
      if (systemKeyboard) systemKeyboardShow.running = true
    }
    Qt.callLater(forcePasswordFocus)
  }

  // The pad wants no keyboard over it; the system one can still come up (the field's input
  // method at lock, the desktop's own handling), so fold it whenever the pad is in charge.
  Process {
    id: systemKeyboardFold
    command: ["busctl", "--user", "call", "sm.puri.OSK0", "/sm/puri/OSK0", "sm.puri.OSK0", "SetVisible", "b", "false"]
  }

  Timer {
    id: foldTimer
    interval: 400
    repeat: false
    onTriggered: if (root.padShown && root.inputEnabled && root.systemKeyboard) systemKeyboardFold.running = true
  }

  onPadShownChanged: if (padShown) foldTimer.restart()

  function clearPassword() {
    passwordTextEdited("")
  }

  function submitCurrentPassword() {
    var submitted = passwordText
    passwordTextEdited("")
    if (submitted.length > 0) submitPassword(submitted)
  }

  function editPassword(text) {
    wakeRequested()
    passwordTextEdited(text)
    if (text.length > 0 && failureMessage.length > 0) clearFailureRequested()
  }

  function syncPasswordText() {
    if (passwordInput.text === passwordText) return
    syncingPasswordText = true
    passwordInput.text = passwordText
    syncingPasswordText = false
  }

  onPasswordTextChanged: syncPasswordText()
  onInputEnabledChanged: {
    if (inputEnabled) Qt.callLater(forcePasswordFocus)
    if (inputEnabled && padShown) foldTimer.restart()
  }
  Component.onCompleted: {
    syncPasswordText()
    if (inputEnabled) Qt.callLater(forcePasswordFocus)
    if (inputEnabled && padShown) foldTimer.restart()
  }

  // Measures the masked password at full size; passwordDotScale compares this
  // against the field width to decide how far the dots must shrink to fit.
  TextMetrics {
    id: dotMetrics
    font.family: Style.font.family
    font.pixelSize: root.passwordDotFontSize
    font.letterSpacing: root.passwordDotLetterSpacing
    text: "●".repeat(passwordInput.text.length)
  }

  Rectangle {
    anchors.fill: parent
    color: Color.background

    Image {
      id: wallpaper
      anchors.fill: parent
      source: root.loadBackground ? root.fileUrl(root.backgroundPath) : ""
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
      cache: false
      sourceSize.width: width
      sourceSize.height: height
    }

    MultiEffect {
      anchors.fill: wallpaper
      source: wallpaper
      autoPaddingEnabled: false
      blurEnabled: root.loadBackground && wallpaper.status === Image.Ready
      blur: 1.0
      blurMax: 128
      blurMultiplier: 1.25
      contrast: -0.08
    }

    MouseArea {
      anchors.fill: parent
      // Off under the glance: a press here would take the swipe up from the glance's handler.
      enabled: !root.glanceActive
      hoverEnabled: !root.padShown
      onClicked: { root.wakeRequested(); root.forcePasswordFocus() }
      onPositionChanged: root.wakeRequested()
    }

    // A hardware keyboard types the PIN too.
    Item {
      id: keypadKeys
      Keys.onPressed: function(event) {
        root.wakeRequested()
        if (root.glanceActive) { root.glanceDismissRequested(); event.accepted = true; return }
        if (!numberPad.enabled) return
        if (event.text.length === 1 && event.text >= "0" && event.text <= "9") root.enterPinDigit(event.text)
        else if (event.key === Qt.Key_Backspace) root.editPassword(root.passwordText.slice(0, -1))
        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) root.submitCurrentPin()
        else if (event.key === Qt.Key_Escape) root.passwordTextEdited("")
        else return
        event.accepted = true
      }
    }

    NumberPad {
      id: numberPad
      objectName: "numberPad"
      visible: root.padShown && !root.glanceActive
      enabled: root.inputEnabled && !root.authenticatingPassword
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      anchors.bottomMargin: root.padBottomMargin
      // What is left above it for the field and a margin.
      maxHeight: parent.height - root.padBottomMargin - root.fieldHeight - Style.space(40) - Style.space(48)
      onDigit: function(value) { root.enterPinDigit(value) }
      onBackspace: root.editPassword(root.passwordText.slice(0, -1))
      onEnter: root.submitCurrentPin()
    }

    BorderSurface {
      id: inputField
      visible: !root.glanceActive
      width: root.fieldWidth
      height: root.fieldHeight
      anchors.horizontalCenter: parent.horizontalCenter
      // Placed with y, not anchors that come and go (the ABC/123 switch changes the layout
      // while the lock is up): above the pad; with the keypad up, centred in the space above
      // it; otherwise centred.
      y: root.padShown ? numberPad.y - Style.space(40) - height
        : Math.round((parent.height - height) / 2) - (root.keypadShown ? (touchKeyboard.height + touchKeyboard.anchors.bottomMargin) / 2 : 0)
      color: Color.lock.background
      borderSpec: root.inputBorderSpec
      radius: Style.cornerRadius
      clip: true

      TextInput {
        id: passwordInput
        anchors.fill: parent
        anchors.topMargin: inputField.borderTop
        // Reserve the fingerprint icon's width on both sides so the centered
        // dots stay symmetric and never slide under the icon as they grow.
        anchors.rightMargin: inputField.borderRight + 18 + root.fieldSideReserve
        anchors.bottomMargin: inputField.borderBottom
        anchors.leftMargin: inputField.borderLeft + 18 + root.fieldSideReserve
        verticalAlignment: TextInput.AlignVCenter
        horizontalAlignment: TextInput.AlignHCenter
        activeFocusOnPress: !root.padShown
        clip: true
        enabled: root.inputEnabled && !root.authenticatingPassword
        readOnly: root.authenticatingPassword
        echoMode: TextInput.Password
        passwordCharacter: "\u25CF"
        passwordMaskDelay: 0
        color: Color.lock.text
        selectionColor: Color.lock.selection
        selectedTextColor: Color.lock.text
        font.family: Style.font.family
        font.pixelSize: text.length > 0 ? Math.max(1, Math.floor(root.passwordDotFontSize * root.passwordDotScale)) : root.fieldFontSize
        font.letterSpacing: text.length > 0 ? root.passwordDotLetterSpacing * root.passwordDotScale : 0
        cursorVisible: activeFocus && root.showPasswordCursor && text.length > 0
        cursorDelegate: Rectangle {
          width: 2
          color: Color.lock.text
          visible: passwordInput.cursorVisible
        }

        onTextChanged: {
          if (!root.syncingPasswordText) root.passwordTextEdited(text)
          if (text.length > 0) {
            root.wakeRequested()
          }
          if (text.length > 0 && root.failureMessage.length > 0) root.clearFailureRequested()
        }

        onAccepted: root.submitCurrentPassword()

        Keys.onPressed: function(event) {
          root.wakeRequested()
          root.touchKeyboardVisible = false
          if (event.key === Qt.Key_Escape || (event.modifiers & Qt.ControlModifier && event.key === Qt.Key_U)) {
            root.passwordTextEdited("")
            event.accepted = true
          }
        }
      }

      Text {
        anchors.fill: passwordInput
        text: root.authenticatingPassword ? "Checking…" : (root.failureMessage.length > 0 ? root.failureMessage : root.placeholderText)
        visible: passwordInput.text.length === 0
        color: root.authenticatingPassword ? Color.lock.text : (root.failureMessage.length > 0 ? Color.lock.textError : Color.lock.placeholder)
        font.family: Style.font.family
        font.pixelSize: root.fieldFontSize
        font.italic: !root.authenticatingPassword && root.failureMessage.length > 0
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
      }

      // ABC / 123 while a PIN is set: the password field with the keyboard, or the number
      // pad. Inside the field's left edge, opposite the fingerprint icon.
      Text {
        id: inputSwitch
        objectName: "inputSwitch"
        textFormat: Text.PlainText
        anchors.left: parent.left
        anchors.leftMargin: inputField.borderLeft + 18
        anchors.verticalCenter: parent.verticalCenter
        visible: root.pinConfigured
        text: root.padShown ? "ABC" : "123"
        color: Color.lock.text
        font.family: Style.font.family
        font.pixelSize: Math.round(root.fieldFontSize * 0.8)
        font.bold: true

        MouseArea {
          // a thumb-sized target around the label
          anchors.centerIn: parent
          width: Math.max(parent.width + 24, 56)
          height: inputField.height
          enabled: root.inputEnabled && !root.authenticatingPassword
          onClicked: root.switchInput()
        }
      }

      // Fingerprint hint pinned inside the field's right edge when a sensor is
      // enrolled, so the user knows they can touch to unlock instead of typing.
      // Matches hyprlock, which draws its fingerprint icon in the same spot.
      Text {
        id: fingerprintIcon
        objectName: "fingerprintIndicator"
        anchors.right: parent.right
        anchors.rightMargin: inputField.borderRight + 18
        anchors.verticalCenter: parent.verticalCenter
        visible: root.fingerprintConfigured
        text: "󰈷"
        color: Color.lock.placeholder
        font.family: Style.font.family
        font.pixelSize: Math.round(root.fieldFontSize * 1.1)
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
      }
    }

    LockGlance {
      id: glance
      objectName: "lockGlance"
      anchors.fill: parent
      visible: root.glanceActive
      rows: root.glanceRows
      onDismissRequested: { root.wakeRequested(); root.glanceDismissRequested() }
    }

    TouchKeyboard {
      id: touchKeyboard
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      anchors.margins: 16
      height: implicitHeight
      visible: root.keypadShown
      enabled: root.inputEnabled && !root.authenticatingPassword
      onTyped: function(text) { root.editPassword(root.passwordText + text) }
      onBackspace: root.editPassword(root.passwordText.slice(0, -1))
      onAccept: root.submitCurrentPassword()
    }
  }

  // A finger tap anywhere wakes the blanked panel and brings up the keypad
  // (a finger has no hover to wake it the way a mouse does). The passive grab
  // leaves the tap to the field and keys below; mice and touchpads never show it.
  Item {
    anchors.fill: parent
    TapHandler {
      acceptedDevices: PointerDevice.TouchScreen
      grabPermissions: PointerHandler.ApprovesTakeOverByAnything
      gesturePolicy: TapHandler.DragThreshold
      onPressedChanged: {
        if (!pressed) return
        root.wakeRequested()
        if (root.glanceActive || root.padShown) return
        root.touchKeyboardVisible = true
        if (root.systemKeyboard) systemKeyboardShow.running = true
      }
    }
  }
}
