import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// An on-screen keyboard for full-screen overlays that filter with a key catcher rather than a
// text field (the menu and the pickers): such an item never asks an input method for one, so a
// touch screen without a keyboard could not type there. show() raises squeekboard through its
// sm.puri.OSK0 D-Bus API (a no-op where none runs); its keys then arrive as ordinary key events.
// While it is up, the overlay's PanelWindow should
//   - end above it:                 margins.bottom: osk.inset
//   - not hold exclusive focus:     WlrLayershell.keyboardFocus: osk.focusMode(<usual mode>)
// Hyprland hands touches to a full-screen overlay even where the keyboard is drawn on top of
// it, and while a surface holds exclusive keyboard focus it drops touches outside it. Call
// hide() when the overlay closes; it only hides a keyboard that show() raised.
Item {
  id: root
  visible: false

  property bool shown: false
  property int keyboardHeight: 0
  readonly property int inset: shown ? keyboardHeight : 0

  function show() {
    setVisible(true)
  }

  function hide() {
    if (root.shown) setVisible(false)
  }

  function focusMode(usual) {
    return root.shown ? WlrKeyboardFocus.OnDemand : usual
  }

  function setVisible(visible) {
    Quickshell.execDetached(["busctl", "--user", "call", "sm.puri.OSK0", "/sm/puri/OSK0", "sm.puri.OSK0", "SetVisible", "b", visible ? "true" : "false"])
    root.shown = visible
    root.keyboardHeight = 0
    probe.tries = 0
    if (visible) probeTimer.restart()
    else probeTimer.stop()
  }

  // Height of squeekboard's layer surface (namespace "osk") in Hyprland's layer list.
  function layerHeight(json) {
    try {
      var monitors = JSON.parse(json)
      for (var name in monitors) {
        var levels = monitors[name].levels || {}
        for (var level in levels) {
          var layers = levels[level]
          for (var i = 0; i < layers.length; i++) {
            if (layers[i].namespace === "osk") return layers[i].h
          }
        }
      }
    } catch (e) {}
    return 0
  }

  // The keyboard is shared: another overlay's hide(), or squeekboard itself, can put it away
  // while this one thinks it is up. Follow its Visible property meanwhile, so the overlay gets
  // its full height and usual focus back.
  Timer {
    interval: 1000
    repeat: true
    running: root.shown
    onTriggered: visibleCheck.running = true
  }

  Process {
    id: visibleCheck
    command: ["busctl", "--user", "get-property", "sm.puri.OSK0", "/sm/puri/OSK0", "sm.puri.OSK0", "Visible"]
    stdout: StdioCollector {
      onStreamFinished: {
        if (root.shown && text.trim() === "b false") {
          root.shown = false
          root.keyboardHeight = 0
          probeTimer.stop()
        }
      }
    }
  }

  // The keyboard maps a moment after SetVisible: look for it for up to a second.
  Timer {
    id: probeTimer
    interval: 150
    onTriggered: probe.running = true
  }

  Process {
    id: probe
    property int tries: 0
    command: ["hyprctl", "layers", "-j"]
    stdout: StdioCollector {
      onStreamFinished: {
        if (!root.shown) return
        var height = root.layerHeight(text)
        if (height > 0) root.keyboardHeight = height
        else if (++probe.tries < 7) probeTimer.restart()
      }
    }
  }
}
