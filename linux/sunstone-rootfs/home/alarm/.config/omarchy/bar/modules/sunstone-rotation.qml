// Rotation lock button for the Omarchy bar (Fire Max 11). Tap toggles sunstone-autorotate's
// lock; the icon is read back from "sunstone-autorotate status" right after the tap, and
// every 10 s for changes made elsewhere (CLI). A command module cannot do this: it only
// re-runs its exec on its interval, so the icon would lag the tap.
// shell.json: { "id": "sunstone.rotation", "type": "qml",
//               "source": "~/.config/omarchy/bar/modules/sunstone-rotation.qml", "fontSize": 20 }
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Ui

BarWidget {
  id: root
  moduleName: "sunstone.rotation"

  property bool locked: false

  function refresh() {
    if (!statusProc.running) statusProc.running = true
  }

  function toggle() {
    if (toggleProc.running) return
    locked = !locked
    toggleProc.running = true
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Process {
    id: statusProc
    command: ["bash", "-lc", "sunstone-autorotate status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.locked = text.trim() === "locked"
    }
  }

  Process {
    id: toggleProc
    command: ["bash", "-lc", "sunstone-autorotate toggle"]
    onExited: root.refresh()
  }

  Timer {
    interval: 10000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.locked ? "󰑸" : "󰑵"
    active: root.locked
    fontSize: Number(root.setting("fontSize", 20))
    horizontalMargin: 7.5
    verticalPadding: 6
    tooltipText: root.locked ? "Rotation locked" : "Auto-rotate"
    onPressed: function(b) { root.toggle() }
  }
}
