import QtQuick
import Quickshell
import qs.Commons

// NotificationCard: the close button is hover-revealed by default and always shown, on a 44 px
// target that the text keeps clear of, when the container says the seat has a touch screen.
ShellRoot {
  id: root

  readonly property string resultPath: Quickshell.env("OMARCHY_QML_TEST_RESULT")
  readonly property string rootPath: Quickshell.env("OMARCHY_PATH")
  property var failures: []

  function fail(message) { failures.push(String(message)) }
  function assertTrue(condition, message) { if (!condition) fail(message) }
  function shellQuote(value) { return "'" + String(value).replace(/'/g, "'\\''") + "'" }
  function writeResult() {
    var payload = JSON.stringify({ ok: failures.length === 0, failures: failures })
    if (resultPath)
      Quickshell.execDetached(["bash", "-lc", "printf '%s' " + shellQuote(payload) + " > " + shellQuote(resultPath)])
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

  Item { id: host; width: 400; height: 300 }

  Timer {
    interval: 1
    running: true
    repeat: false
    onTriggered: {
      try {
        var component = Qt.createComponent("file://" + root.rootPath + "/shell/plugins/notifications/components/NotificationCard.qml", Component.PreferSynchronous)
        if (component.status !== Component.Ready) {
          root.fail("NotificationCard failed to load: " + component.errorString())
          return
        }
        var card = component.createObject(host, { width: 380, summary: "Screenshot taken", body: "Tap to edit", fontFamily: Style.font.family })
        if (!card) {
          root.fail("NotificationCard failed to instantiate: " + component.errorString())
          return
        }
        var close = root.findChild(card, "notificationCloseButton")
        root.assertTrue(close !== null, "the card has a close button")
        root.assertTrue(close && !close.visible, "with a mouse the close button is hidden until hover")
        root.assertTrue(close && close.width === Style.space(18), "the hover close is small, got " + (close ? close.width : "?"))

        card.closeButtonShown = true
        root.assertTrue(close.visible, "on a touch screen the close button is always shown (visible " + close.visible + ", opacity " + close.opacity + ")")
        root.assertTrue(close.width === Style.space(44) && close.height === Style.space(44), "the touch close is a 44 px target, got " + close.width + "x" + close.height)
        root.assertTrue(close.x + close.width <= card.width, "the touch close sits inside the card")

        var closed = 0
        card.closeRequested.connect(function() { closed += 1 })
        var area = close.children[close.children.length - 1]
        area.clicked(null)
        root.assertTrue(closed === 1, "a click on the close button asks to close, got " + closed)

        card.destroy()
      } catch (error) {
        root.fail("notification touch close fixture threw: " + error)
      } finally {
        root.writeResult()
      }
    }
  }
}
