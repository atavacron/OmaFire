import QtQuick 6.11
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Ui

// Lock PIN overlay (Setup > Security > Lock PIN; Remove > Security > Lock PIN with
// {"mode":"remove"}): PinCard on its own number pad over a dimmed screen, so a touch-only
// tablet sets its PIN without a terminal or the on-screen keyboard.
Item {
  id: root

  property var shell: null
  property var manifest: null
  property bool opened: false

  function open(payloadJson) {
    var mode = "set"
    try {
      var payload = JSON.parse(payloadJson || "{}")
      if (payload && payload.mode) mode = String(payload.mode)
    } catch (error) {}
    root.opened = true
    card.start(mode)
  }

  function close() {
    root.opened = false
  }

  function dismiss(result) {
    root.close()
    if (result === "set") Quickshell.execDetached(["omarchy-notification-send", "Lock PIN set", "The lock screen shows a number pad now."])
    else if (result === "removed") Quickshell.execDetached(["omarchy-notification-send", "Lock PIN removed", "The lock screen asks for your password again."])
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "omarchy.lock-pin")
  }

  PanelWindow {
    id: panel
    visible: root.opened
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "omarchy-lock-pin"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusionMode: ExclusionMode.Ignore

    Rectangle {
      anchors.fill: parent
      color: Color.menu.background
      opacity: 0.6
      MouseArea { anchors.fill: parent; onClicked: root.dismiss("cancelled") }
    }

    PinCard {
      id: card
      width: Math.min(Style.space(520), panel.width - Style.space(32))
      height: Math.min(Style.space(560), panel.height - Style.space(32))
      anchors.centerIn: parent
      onDone: function(result) { root.dismiss(result) }
    }
  }
}
