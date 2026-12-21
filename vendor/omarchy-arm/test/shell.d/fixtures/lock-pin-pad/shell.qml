import QtQuick
import Quickshell
import qs.Commons

ShellRoot {
  id: root

  readonly property string resultPath: Quickshell.env("OMARCHY_QML_TEST_RESULT")
  readonly property string rootPath: Quickshell.env("OMARCHY_PATH")
  property var failures: []

  function fail(message) {
    failures.push(String(message))
  }

  function assertTrue(condition, message) {
    if (!condition) fail(message)
  }

  function shellQuote(value) {
    return "'" + String(value).replace(/'/g, "'\\''") + "'"
  }

  function writeResult() {
    var payload = JSON.stringify({
      ok: failures.length === 0,
      failures: failures
    })

    if (resultPath) {
      Quickshell.execDetached(["bash", "-lc", "printf '%s' " + shellQuote(payload) + " > " + shellQuote(resultPath)])
    }
  }

  function findChild(item, name) {
    if (!item) return null
    if (item.objectName === name) return item
    for (var i = 0; i < item.children.length; i++) {
      var found = findChild(item.children[i], name)
      if (found) return found
    }
    return null
  }

  Item { id: host; width: 1000; height: 600 }

  Timer {
    interval: 1
    running: true
    repeat: false
    onTriggered: {
      try {
        var component = Qt.createComponent("file://" + root.rootPath + "/shell/plugins/lock/LockView.qml", Component.PreferSynchronous)
        if (component.status !== Component.Ready) {
          root.fail("LockView failed to load: " + component.errorString())
          return
        }

        var view = component.createObject(host, { width: 1000, height: 600, loadBackground: false })
        if (!view) {
          root.fail("LockView failed to instantiate: " + component.errorString())
          return
        }

        var pins = []
        var passwords = []
        view.submitPin.connect(function(pin) { pins.push(pin) })
        view.submitPassword.connect(function(password) { passwords.push(password) })
        view.passwordTextEdited.connect(function(text) { view.passwordText = text })

        var pad = root.findChild(view, "numberPad")
        var inputSwitch = root.findChild(view, "inputSwitch")
        root.assertTrue(pad !== null, "LockView has a number pad")
        root.assertTrue(inputSwitch !== null, "LockView has an ABC/123 switch")

        // No PIN: the password field, no pad, no switch.
        root.assertTrue(!view.padShown, "without a PIN the pad is not shown")
        root.assertTrue(pad && !pad.visible, "without a PIN the pad is hidden")
        root.assertTrue(inputSwitch && !inputSwitch.visible, "without a PIN there is no ABC/123 switch")
        root.assertTrue(view.placeholderText === "Enter Password", "without a PIN the field asks for the password, got " + view.placeholderText)

        // A four-digit PIN: the pad is up and submits by itself at four digits.
        view.pinConfigured = true
        view.pinLength = 4
        root.assertTrue(view.padShown, "with a PIN the pad is shown")
        root.assertTrue(pad.visible, "with a PIN the pad is visible")
        root.assertTrue(inputSwitch.visible && inputSwitch.text === "ABC", "with a PIN the switch offers ABC, got " + inputSwitch.text)
        root.assertTrue(view.placeholderText === "Enter PIN", "with a PIN the field asks for the PIN, got " + view.placeholderText)
        root.assertTrue(pad.y + pad.height <= view.height, "the pad fits on the screen")
        root.assertTrue(view.children[0].children.length > 0, "the view has content")

        pad.digit("1")
        pad.digit("2")
        pad.digit("3")
        root.assertTrue(view.passwordText === "123", "digits go into the field, got '" + view.passwordText + "'")
        root.assertTrue(pins.length === 0, "three digits do not submit")
        pad.backspace()
        root.assertTrue(view.passwordText === "12", "backspace removes a digit, got '" + view.passwordText + "'")
        pad.digit("3")
        pad.digit("4")
        root.assertTrue(pins.length === 1 && pins[0] === "1234", "the fourth digit submits the PIN, got " + JSON.stringify(pins))
        root.assertTrue(view.passwordText === "", "the field is cleared after submitting, got '" + view.passwordText + "'")
        root.assertTrue(passwords.length === 0, "the PIN never goes down the password path")

        // Enter submits a shorter entry too (the length is only a convenience).
        pad.digit("9")
        pad.enter()
        root.assertTrue(pins.length === 2 && pins[1] === "9", "enter submits what is typed, got " + JSON.stringify(pins))

        // ABC: the password field and keyboard; 123: back to the pad.
        view.switchInput()
        root.assertTrue(!view.padShown, "ABC switches to the password")
        root.assertTrue(!pad.visible, "the pad hides for the password")
        root.assertTrue(inputSwitch.text === "123", "the switch now offers 123, got " + inputSwitch.text)
        root.assertTrue(view.placeholderText === "Enter Password", "the field asks for the password after ABC, got " + view.placeholderText)
        view.passwordText = "secret"
        view.submitCurrentPassword()
        root.assertTrue(passwords.length === 1 && passwords[0] === "secret", "the password path still works, got " + JSON.stringify(passwords))
        root.assertTrue(pins.length === 2, "a password does not go down the PIN path")
        view.switchInput()
        root.assertTrue(view.padShown && pad.visible, "123 brings the pad back")

        // The field sits above the pad.
        var field = null
        for (var i = 0; i < view.children[0].children.length; i++) {
          var child = view.children[0].children[i]
          if (child.width === view.fieldWidth && child.height === view.fieldHeight) field = child
        }
        root.assertTrue(field !== null, "found the input field")
        root.assertTrue(field && field.y + field.height <= pad.y, "the field sits above the pad (field bottom " + (field ? field.y + field.height : "?") + ", pad top " + pad.y + ")")

        // The glance: shown over the pad on a touch device, dismissed by a key or the swipe.
        view.pinConfigured = true
        view.glanceShown = true
        var glance = root.findChild(view, "lockGlance")
        root.assertTrue(glance !== null && glance.visible, "with a PIN and glanceShown the glance is visible")
        root.assertTrue(!pad.visible, "the pad hides under the glance")
        view.glanceRows = [
          { file: "1-1.json", summary: "Battery low", body: "Plug in soon", app: "QA", timestamp: Date.now() - 60000, urgency: 1 },
          { file: "2-2.json", summary: "Backup failed", body: "", app: "QA", timestamp: Date.now(), urgency: 2 },
          { file: "3-3.json", summary: "Three", app: "QA", timestamp: Date.now(), urgency: 1 },
          { file: "4-4.json", summary: "Four", app: "QA", timestamp: Date.now(), urgency: 1 }
        ]
        root.assertTrue(root.findChild(view, "glance-1-1.json") !== null, "a notification shows as a glance card")
        root.assertTrue(root.findChild(view, "glance-4-4.json") === null && root.findChild(view, "glanceMore").visible, "only three cards show, the rest as a count")
        root.assertTrue(root.findChild(view, "glanceTime").text.length === 5, "the glance shows the time, got " + root.findChild(view, "glanceTime").text)
        var dismissed = 0
        view.glanceDismissRequested.connect(function() { dismissed += 1 })
        glance.dismissRequested()
        root.assertTrue(dismissed === 1, "the glance asks to be dismissed on a swipe up")
        view.glanceShown = false
        root.assertTrue(!glance.visible && pad.visible, "without the glance the pad is back")
        view.glanceRows = []

        // Removing the PIN under the lock goes back to the password.
        view.pinConfigured = false
        root.assertTrue(!view.padShown && !pad.visible && !inputSwitch.visible, "without a PIN again the pad and switch go away")

        view.destroy()
      } catch (error) {
        root.fail("lock pin pad fixture threw: " + error)
      } finally {
        root.writeResult()
      }
    }
  }
}
