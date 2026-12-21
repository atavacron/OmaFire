import QtQuick 6.11
import qs.Commons
import qs.Ui

// One quick-settings toggle: glyph, name and a one-line status, sized for a thumb. Active
// tiles take the accent fill and border; tiles whose backend is missing stay on screen dimmed
// and ignore taps. A tile with `details` has a chevron at its right edge (its own thumb-wide
// target) and a long-press anywhere opens the same thing, while a plain tap still toggles.
// After omarchy-mobile's Tile.qml (MIT).
BorderSurface {
  id: root

  property string icon: ""
  property string label: ""
  property string status: ""
  property bool active: false
  property bool available: true
  property bool details: false

  property color foreground: Color.popups.text
  property color accent: Color.accent

  signal clicked()
  signal detailsRequested()

  implicitHeight: Math.max(56, Style.space(60))
  radius: Style.cornerRadius

  readonly property real dim: available ? 1 : 0.45
  readonly property bool pressed: touch.pressed && available
  readonly property int chevronWidth: details ? Math.max(40, Style.space(40)) : 0

  color: pressed ? Style.pressedFillFor(foreground, accent)
    : active ? Util.alpha(accent, Style.selectedFillAlpha)
    : Style.normalFillFor(foreground, accent)
  borderSpec: active ? Border.flat(accent, Math.max(1, Style.space(2))) : Border.controlSpec("normal", foreground, accent)

  Behavior on color { ColorAnimation { duration: 120 } }

  Text {
    id: glyph
    anchors.left: parent.left
    anchors.leftMargin: root.borderLeft + Style.spacing.lg
    anchors.verticalCenter: parent.verticalCenter
    width: Style.font.display
    horizontalAlignment: Text.AlignHCenter
    textFormat: Text.PlainText
    text: root.icon
    color: root.active ? root.accent : root.foreground
    opacity: root.dim
    font.family: Style.font.family
    font.pixelSize: Style.font.display
  }

  Column {
    anchors.left: glyph.right
    anchors.leftMargin: Style.spacing.lg
    anchors.right: parent.right
    anchors.rightMargin: root.borderRight + Style.spacing.xxs + root.chevronWidth
    anchors.verticalCenter: parent.verticalCenter
    spacing: Style.spacing.xxs

    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: root.label
      color: root.foreground
      opacity: root.dim
      font.family: Style.font.family
      font.pixelSize: Style.font.subtitle
      font.bold: true
      elide: Text.ElideRight
    }

    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: root.status
      visible: text !== ""
      color: Qt.darker(root.foreground, 1.4)
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      elide: Text.ElideRight
    }
  }

  // Below the chevron, so the chevron's taps never toggle. The passive grab lets a drag that
  // starts on a tile go on to the sheet.
  Item {
    anchors.fill: parent

    TapHandler {
      id: touch
      enabled: root.available
      gesturePolicy: TapHandler.DragThreshold
      cursorShape: Qt.PointingHandCursor
      longPressThreshold: 0.45
      onTapped: root.clicked()
      onLongPressed: if (root.details) root.detailsRequested()
    }
  }

  Item {
    id: chevron
    visible: root.details
    opacity: root.dim
    anchors.top: parent.top
    anchors.bottom: parent.bottom
    anchors.right: parent.right
    anchors.rightMargin: root.borderRight
    width: root.chevronWidth

    Rectangle {
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      width: 1
      height: parent.height * 0.5
      color: Util.alpha(root.foreground, 0.2)
    }

    Rectangle {
      anchors.fill: parent
      anchors.margins: Style.spacing.xxs
      radius: Style.cornerRadius
      color: chevronTouch.pressed ? Style.pressedFillFor(root.foreground, root.accent) : "transparent"
    }

    Text {
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: "󰅂"
      color: root.active ? root.accent : root.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.title
    }

    MouseArea {
      id: chevronTouch
      anchors.fill: parent
      enabled: root.available
      cursorShape: Qt.PointingHandCursor
      onClicked: root.detailsRequested()
    }
  }
}
