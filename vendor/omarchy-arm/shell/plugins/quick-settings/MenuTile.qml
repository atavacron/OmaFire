import QtQuick 6.11
import qs.Commons
import qs.Ui

// One menu row as a touch tile: the row's glyph (or an app's icon image), its label, and a
// chevron when it opens a submenu. Dimmed and inert when the row is disabled.
BorderSurface {
  id: root

  property string icon: ""
  property string iconFont: ""
  // An app's icon image, resolved by the caller through the shell's AppLibrary.
  property string appIconSource: ""
  property string label: ""
  // Where a search found the row (its menu path); empty on a plain listing.
  property string detail: ""
  property bool submenu: false
  property bool disabled: false

  property color foreground: Color.popups.text
  property color accent: Color.accent

  signal clicked()

  implicitHeight: Math.max(52, Style.space(56))
  radius: Style.cornerRadius

  readonly property real dim: disabled ? 0.45 : 1
  readonly property bool pressed: touch.pressed && !disabled

  color: pressed ? Style.pressedFillFor(foreground, accent) : Style.normalFillFor(foreground, accent)
  borderSpec: Border.controlSpec("normal", foreground, accent)

  Behavior on color { ColorAnimation { duration: 120 } }

  Item {
    id: glyphSlot
    anchors.left: parent.left
    anchors.leftMargin: root.borderLeft + Style.spacing.lg
    anchors.verticalCenter: parent.verticalCenter
    width: Style.font.display
    height: Style.font.display
    opacity: root.dim

    Image {
      id: appImage
      anchors.fill: parent
      source: root.appIconSource
      visible: root.appIconSource !== "" && status === Image.Ready
      sourceSize.width: width * 2
      sourceSize.height: height * 2
      fillMode: Image.PreserveAspectFit
      asynchronous: true
      smooth: true
    }

    Text {
      anchors.centerIn: parent
      visible: !appImage.visible
      textFormat: Text.PlainText
      text: root.icon
      color: root.foreground
      font.family: root.iconFont || Style.font.family
      font.pixelSize: Style.font.title
    }
  }

  Column {
    anchors.left: glyphSlot.right
    anchors.leftMargin: Style.spacing.lg
    anchors.right: chevronText.visible ? chevronText.left : parent.right
    anchors.rightMargin: Style.spacing.lg + root.borderRight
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
      objectName: "tileDetail"
      width: parent.width
      visible: root.detail !== ""
      textFormat: Text.PlainText
      text: root.detail
      color: Qt.darker(root.foreground, 1.4)
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      elide: Text.ElideRight
    }
  }

  Text {
    id: chevronText
    visible: root.submenu
    anchors.right: parent.right
    anchors.rightMargin: root.borderRight + Style.spacing.lg
    anchors.verticalCenter: parent.verticalCenter
    textFormat: Text.PlainText
    text: "󰅂"
    color: root.foreground
    opacity: root.dim
    font.family: Style.font.family
    font.pixelSize: Style.font.title
  }

  TapHandler {
    id: touch
    enabled: !root.disabled
    gesturePolicy: TapHandler.DragThreshold
    cursorShape: Qt.PointingHandCursor
    onTapped: root.clicked()
  }
}
