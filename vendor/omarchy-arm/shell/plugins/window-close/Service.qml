import QtQuick 6.11
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons

// A floating close button in the top-right corner of the screen, over the active window, for a
// touch screen: apps that draw no close control of their own (an image viewer, a document
// previewer, a TUI) could otherwise only be closed with a three-finger swipe. Shown while
// ~/.local/state/omarchy/toggles/window-close-button exists (the sunstone tablet ships it) and a
// window is active; a tap closes that window.
Item {
  id: root

  property var shell: null
  property bool enabled: false
  readonly property var toplevel: ToplevelManager.activeToplevel
  // Windows that are not apps to close: the screensaver ends on any touch anyway.
  readonly property var skip: ["org.omarchy.screensaver"]
  readonly property bool closable: toplevel !== null && toplevel !== undefined && skip.indexOf(String(toplevel.appId || "")) < 0

  FileView {
    path: Quickshell.env("HOME") + "/.local/state/omarchy/toggles/window-close-button"
    watchChanges: true
    printErrors: false
    onLoaded: root.enabled = true
    onLoadFailed: root.enabled = false
    onFileChanged: reload()
  }

  PanelWindow {
    id: panel
    visible: root.enabled && root.closable
    anchors { top: true; right: true }
    // Just under the bar, clear of the corner.
    margins.top: Style.space(40)
    margins.right: Style.space(6)
    implicitWidth: Style.space(44)
    implicitHeight: Style.space(44)
    color: "transparent"
    WlrLayershell.namespace: "omarchy-window-close"
    WlrLayershell.layer: WlrLayer.Top
    exclusionMode: ExclusionMode.Ignore

    Rectangle {
      id: button
      anchors.centerIn: parent
      width: Style.space(36)
      height: width
      radius: width / 2
      color: tap.pressed ? Color.accent : Color.popups.background
      opacity: tap.pressed ? 1 : 0.85
      border.width: 1
      border.color: Color.popups.border

      Text {
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: "󰅖"
        color: tap.pressed ? Color.popups.background : Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.heading
      }

      TapHandler {
        id: tap
        gesturePolicy: TapHandler.ReleaseWithinBounds
        onTapped: if (root.toplevel) root.toplevel.close()
      }
    }
  }
}
