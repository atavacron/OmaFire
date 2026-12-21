import QtQuick 6.11
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Ui

// Centered brightness card on a light scrim: a slider for the backlight and an
// Auto switch for sunstone-autobrightness (the ambient light sensor). Esc or a
// tap on the scrim dismiss it. Built for the touch tablet, where there are no
// brightness keys; `omarchy-shell shell summon omarchy.brightness '{}'`.
//
// Dragging the slider sets the backlight directly (brightnessctl) and locks the
// follower, so the level sticks; Auto unlocks it (`sunstone-autobrightness
// resume`, no OSD since the card itself shows the level). While the card is up
// the state is re-read every second, so the slider follows the sensor in Auto.
Item {
  id: root

  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property var shell: null
  property var manifest: null

  property bool opened: false
  property int percent: 0
  property bool auto: false
  property bool dragging: false
  property int pendingPercent: -1

  readonly property string device: "lcd-backlight"
  readonly property string fontFamily: Style.font.family
  readonly property color cardBackground: Color.popups.background
  readonly property color cardForeground: Color.foreground
  readonly property color dim: Qt.rgba(cardForeground.r, cardForeground.g, cardForeground.b, 0.6)

  function open(payloadJson) {
    root.opened = true
    refresh()
    Qt.callLater(function() {
      if (root.opened) keyCatcher.forceActiveFocus()
    })
  }

  function close() {
    root.opened = false
    root.dragging = false
    if (readProc.running) readProc.running = false
  }

  function dismiss() {
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "omarchy.brightness")
    else close()
  }

  function refresh() {
    if (readProc.running || root.dragging) return
    readProc.running = true
  }

  function applyState(text) {
    var parts = String(text || "").trim().split(/\s+/)
    if (parts.length < 3) return
    var cur = parseInt(parts[0], 10), max = parseInt(parts[1], 10)
    if (isFinite(cur) && isFinite(max) && max > 0 && !root.dragging)
      root.percent = Math.round(cur * 100 / max)
    root.auto = parts[2] === "unlocked"
  }

  // Slider moves arrive continuously; the backlight write is coalesced to one
  // in flight at a time (the last requested level wins).
  function requestPercent(p) {
    p = Math.max(1, Math.min(100, Math.round(p)))
    root.percent = p
    root.auto = false
    root.pendingPercent = p
    if (!setProc.running) flushPending()
  }

  function flushPending() {
    if (root.pendingPercent < 0) return
    var p = root.pendingPercent
    root.pendingPercent = -1
    setProc.command = ["bash", "-c",
      "sunstone-autobrightness lock; brightnessctl -q -d " + root.device + " set " + p + "%"]
    setProc.running = true
  }

  function setAuto(on) {
    root.auto = on
    autoProc.command = ["sunstone-autobrightness", on ? "resume" : "lock"]
    autoProc.running = true
  }

  Process {
    id: readProc
    command: ["bash", "-c",
      "echo $(brightnessctl -d " + root.device + " get) $(brightnessctl -d " + root.device + " max) $(sunstone-autobrightness status)"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: if (root.opened) root.applyState(text)
    }
  }

  Process {
    id: setProc
    onExited: root.flushPending()
  }

  Process {
    id: autoProc
  }

  Timer {
    interval: 1000
    repeat: true
    running: root.opened
    onTriggered: root.refresh()
  }

  PanelWindow {
    visible: root.opened
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "omarchy-brightness"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    Rectangle {
      anchors.fill: parent
      color: Qt.rgba(0, 0, 0, 0.35)

      MouseArea {
        anchors.fill: parent
        onClicked: root.dismiss()
      }
    }

    Item {
      id: keyCatcher
      anchors.fill: parent
      focus: true

      Keys.onEscapePressed: root.dismiss()

      Rectangle {
        id: card
        anchors.centerIn: parent
        width: Math.min(keyCatcher.width - Style.space(32), Style.space(420))
        height: content.implicitHeight + Style.space(48)
        radius: Style.cornerRadius
        color: root.cardBackground
        border.width: Math.max(1, Style.space(2))
        border.color: Color.popups.border

        // Swallow taps so only the scrim outside the card dismisses.
        MouseArea { anchors.fill: parent; onClicked: {} }

        ColumnLayout {
          id: content
          anchors.fill: parent
          anchors.margins: Style.space(24)
          spacing: Style.space(20)

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(12)

            Text {
              text: "󰃠"
              color: root.cardForeground
              font.family: root.fontFamily
              font.pixelSize: Style.font.title * 1.4
            }

            Text {
              text: "Brightness"
              color: root.cardForeground
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.weight: Font.DemiBold
              Layout.fillWidth: true
            }

            Text {
              text: root.percent + "%"
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
            }
          }

          // Tall hit area: a finger needs more than the track's few pixels.
          Item {
            Layout.fillWidth: true
            implicitHeight: Style.space(44)

            PanelSlider {
              id: slider
              anchors.fill: parent
              anchors.leftMargin: Style.space(6)
              anchors.rightMargin: Style.space(6)
              minimum: 1
              maximum: 100
              step: 1
              integer: true
              value: root.percent
              knobSize: Math.max(22, Math.round(Style.spacing.controlHeight * 0.6))
              trackHeight: Math.max(6, Math.round(Style.spacing.controlHeight * 0.16))

              onMoved: function(v) { root.dragging = true; root.requestPercent(v) }
              onReleased: function(v) { root.requestPercent(v); root.dragging = false }
            }
          }

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(12)

            ColumnLayout {
              Layout.fillWidth: true
              spacing: Style.space(2)

              Text {
                text: "Auto"
                color: root.cardForeground
                font.family: root.fontFamily
                font.pixelSize: Style.font.subtitle
              }

              Text {
                text: "Follow the ambient light sensor"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }

            ToggleSwitch {
              checked: root.auto
              foreground: root.cardForeground
              Layout.alignment: Qt.AlignVCenter
              onToggled: root.setAuto(!root.auto)
            }
          }
        }
      }
    }
  }
}
