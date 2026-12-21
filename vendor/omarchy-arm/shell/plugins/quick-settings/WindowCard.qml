import QtQuick 6.11
import qs.Commons
import qs.Ui

// One open window in the recents page: the app's icon, the window's title and the app's name;
// the active one is outlined. Tap switches to it, the x closes it.
BorderSurface {
  id: root

  property string title: ""
  property string appLabel: ""
  property string appIconSource: ""
  property bool active: false
  property color foreground: Color.popups.text
  property color accent: Color.accent

  signal clicked()
  signal closeRequested()

  implicitHeight: Math.max(60, Style.space(64))
  radius: Style.cornerRadius
  color: tap.pressed ? Style.pressedFillFor(foreground, accent) : (active ? Util.alpha(accent, Style.selectedFillAlpha) : Style.normalFillFor(foreground, accent))
  borderSpec: active ? Border.flat(accent, Math.max(1, Style.space(2))) : Border.controlSpec("normal", foreground, accent)

  Item {
    id: iconSlot
    anchors.left: parent.left
    anchors.leftMargin: root.borderLeft + Style.spacing.lg
    anchors.verticalCenter: parent.verticalCenter
    width: Style.space(36)
    height: width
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
      text: "󰖯"
      color: root.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.display
    }
  }

  Column {
    anchors.left: iconSlot.right
    anchors.leftMargin: Style.spacing.lg
    anchors.right: closeButton.left
    anchors.rightMargin: Style.spacing.xxs
    anchors.verticalCenter: parent.verticalCenter
    spacing: Style.spacing.xxs
    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: root.title || root.appLabel
      color: root.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.subtitle
      font.bold: true
      elide: Text.ElideRight
    }
    Text {
      width: parent.width
      visible: text !== "" && text !== root.title
      textFormat: Text.PlainText
      text: root.appLabel
      color: Qt.darker(root.foreground, 1.4)
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      elide: Text.ElideRight
    }
  }

  TapHandler {
    id: tap
    gesturePolicy: TapHandler.DragThreshold
    onTapped: root.clicked()
  }

  Item {
    id: closeButton
    objectName: "cardClose"
    anchors.right: parent.right
    anchors.rightMargin: root.borderRight
    anchors.top: parent.top
    anchors.bottom: parent.bottom
    width: Math.max(44, Style.space(44))
    Rectangle {
      anchors.centerIn: parent
      width: Style.space(28)
      height: width
      radius: width / 2
      color: root.foreground
      opacity: closeTap.pressed ? 0.18 : 0
    }
    Text {
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: "✕"
      color: Qt.darker(root.foreground, 1.3)
      font.family: Style.font.family
      font.pixelSize: Style.font.title
    }
    TapHandler { id: closeTap; gesturePolicy: TapHandler.ReleaseWithinBounds; onTapped: root.closeRequested() }
  }
}
