import QtQuick
import Quickshell.Io
import qs.Ui

BarIndicator {
  id: root

  property string state: "idle"
  property string icon: ""
  // omarchy-voxtype-status says "unavailable" when Voxtype is not installed:
  // nothing to toggle then, so the mic stays out of the bar.
  readonly property bool available: state !== "unavailable"

  active: state === "recording" || state === "transcribing"
  activeText: icon
  inactiveText: "󰍬"
  activeTooltipText: state === "recording" ? "Recording: tap to stop" : state
  inactiveTooltipText: "Tap to dictate"
  visible: available && belongsInBlock && (text !== "" || keepSpace)

  function update(raw) {
    var data = extractData(raw)

    state = String(data.alt || data.class || "idle")
    if (state === "recording") icon = "󰍬"
    else if (state === "transcribing") icon = "󰔟"
    else icon = ""
  }

  Process {
    command: ["bash", "-c", "omarchy-voxtype-status"]
    running: true
    stdout: SplitParser {
      onRead: function(data) { root.update(data) }
    }
  }

  // A tap (or left click) starts and stops dictation, so a touchscreen with no
  // keyboard for F9 / Super+Ctrl+X can dictate; right click opens the settings.
  onPressed: function(button) {
    if (!root.bar) return
    if (button === Qt.RightButton) root.bar.run("omarchy-voxtype-config")
    else root.bar.run("voxtype record toggle")
  }
}
