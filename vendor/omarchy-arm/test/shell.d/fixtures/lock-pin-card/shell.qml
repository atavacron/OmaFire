import QtQuick
import Quickshell
import qs.Commons

// Drives PinCard against the real omarchy-lock-pin helper (HOME is a scratch dir): set a PIN
// through the pad, change it through the current step, remove it in remove mode.
ShellRoot {
  id: root

  readonly property string resultPath: Quickshell.env("OMARCHY_QML_TEST_RESULT")
  readonly property string rootPath: Quickshell.env("OMARCHY_PATH")
  property var failures: []
  property var card: null
  property var results: []
  property int stage: 0

  function fail(message) { failures.push(String(message)) }
  function assertTrue(condition, message) { if (!condition) fail(message) }
  function shellQuote(value) { return "'" + String(value).replace(/'/g, "'\\''") + "'" }

  function writeResult() {
    var payload = JSON.stringify({ ok: failures.length === 0, failures: failures })
    if (resultPath)
      Quickshell.execDetached(["bash", "-lc", "printf '%s' " + shellQuote(payload) + " > " + shellQuote(resultPath)])
  }

  function type(text) {
    for (var i = 0; i < text.length; i++) card.digit(text[i])
  }

  function finish() {
    if (card) card.destroy()
    writeResult()
    Qt.quit()
  }

  Item { id: host; width: 520; height: 560 }

  // Each stage waits for the helper processes with a short timer.
  Timer {
    id: tick
    interval: 400
    repeat: true
    running: false
    onTriggered: root.next()
  }

  function next() {
    try {
      stage += 1
      if (stage === 1) {
        // No PIN: starts on "new".
        root.assertTrue(card.step === "new", "with no PIN the card starts on the new step, got " + card.step)
        root.assertTrue(!card.hasPin, "no PIN is reported")
        root.type("123")
        card.submit()
        root.assertTrue(card.step === "new" && card.message.indexOf("at least") >= 0, "a short PIN is refused on the new step, got " + card.step + " / " + card.message)
        card.backspace(); card.backspace(); card.backspace()
        root.type("2468")
        card.submit()
        root.assertTrue(card.step === "confirm" && card.entered === "", "four digits go to confirm with an empty field, got " + card.step + " / '" + card.entered + "'")
        root.type("2469")
        root.assertTrue(card.step === "new" && card.message.indexOf("differ") >= 0, "a different confirmation goes back to new, got " + card.step + " / " + card.message)
        root.type("2468")
        card.submit()
        root.type("246")
        root.assertTrue(results.length === 0, "three confirm digits do not finish")
        root.type("8")
        // The set process runs now.
      } else if (stage === 2) {
        root.assertTrue(results.length === 1 && results[0] === "set", "the matching confirmation sets the PIN, got " + JSON.stringify(results))
        // Change: the current PIN first, and it submits by itself at the stored length.
        card.start("set")
      } else if (stage === 3) {
        root.assertTrue(card.step === "current" && card.hasPin && card.pinLength === 4, "with a PIN the card starts on current (length 4), got " + card.step + " / " + card.pinLength)
        root.type("0000")
      } else if (stage === 4) {
        root.assertTrue(card.step === "current" && card.message === "Wrong PIN.", "a wrong current PIN is refused, got " + card.step + " / " + card.message)
        root.type("2468")
      } else if (stage === 5) {
        root.assertTrue(card.step === "new", "the right current PIN goes to new, got " + card.step)
        root.type("135790"); card.submit()
        root.type("135790")
      } else if (stage === 6) {
        root.assertTrue(results.length === 2 && results[1] === "set", "the changed PIN is set, got " + JSON.stringify(results))
        card.start("remove")
      } else if (stage === 7) {
        root.assertTrue(card.step === "current" && card.pinLength === 6, "remove asks for the current PIN (length 6), got " + card.step + " / " + card.pinLength)
        root.type("135790")
      } else if (stage === 8) {
        root.assertTrue(results.length === 3 && results[2] === "removed", "the right PIN removes it, got " + JSON.stringify(results))
        card.start("remove")
      } else if (stage === 9) {
        root.assertTrue(results.length === 4 && results[3] === "none", "remove with no PIN finishes at once, got " + JSON.stringify(results))
        tick.stop()
        root.finish()
      }
    } catch (error) {
      root.fail("lock pin card fixture threw: " + error)
      tick.stop()
      root.finish()
    }
  }

  Timer {
    interval: 1
    running: true
    repeat: false
    onTriggered: {
      var component = Qt.createComponent("file://" + root.rootPath + "/shell/plugins/lock-pin/PinCard.qml", Component.PreferSynchronous)
      if (component.status !== Component.Ready) {
        root.fail("PinCard failed to load: " + component.errorString())
        root.finish()
        return
      }
      root.card = component.createObject(host, { width: 520, height: 560 })
      if (!root.card) {
        root.fail("PinCard failed to instantiate: " + component.errorString())
        root.finish()
        return
      }
      root.card.done.connect(function(result) { root.results.push(result) })
      root.card.start("set")
      tick.start()
    }
  }
}
