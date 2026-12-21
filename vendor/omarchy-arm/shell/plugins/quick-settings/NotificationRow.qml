import QtQuick 6.11
import qs.Commons
import qs.Ui

// One notification in the shade: the app's icon or glyph, the summary, the body on one line,
// how long ago, and an x that takes it away. A live toast (still on screen) is marked.
BorderSurface {
  id: root

  property string app: ""
  property string summary: ""
  property string body: ""
  property string glyph: ""
  property string appIconSource: ""
  property string when: ""
  property bool live: false
  property bool urgent: false
  property color foreground: Color.popups.text
  property color accent: Color.accent

  signal clicked()
  signal forget()

  implicitHeight: Math.max(Style.space(56), column.implicitHeight + Style.space(20))
  radius: Style.cornerRadius
  color: tap.pressed ? Style.pressedFillFor(foreground, accent) : Style.normalFillFor(foreground, accent)
  borderSpec: urgent ? Border.flat(Color.urgent, Math.max(1, Style.space(2))) : Border.controlSpec("normal", foreground, accent)

  Item {
    id: iconSlot
    anchors.left: parent.left
    anchors.leftMargin: root.borderLeft + Style.spacing.lg
    anchors.verticalCenter: parent.verticalCenter
    width: Style.space(32)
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
      text: root.glyph || "󰂚"
      color: root.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.title
    }
  }

  Column {
    id: column
    anchors.left: iconSlot.right
    anchors.leftMargin: Style.spacing.lg
    anchors.right: closeButton.left
    anchors.rightMargin: Style.spacing.xxs
    anchors.verticalCenter: parent.verticalCenter
    spacing: Style.spacing.xxs

    Row {
      width: parent.width
      spacing: Style.spacing.lg
      Text {
        width: parent.width - whenText.width - parent.spacing
        textFormat: Text.PlainText
        text: root.summary || root.app
        color: root.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.subtitle
        font.bold: true
        elide: Text.ElideRight
      }
      Text {
        id: whenText
        textFormat: Text.PlainText
        text: root.when
        color: Qt.darker(root.foreground, 1.4)
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }
    }
    Text {
      width: parent.width
      visible: text !== ""
      textFormat: Text.PlainText
      text: root.body
      color: Qt.darker(root.foreground, 1.2)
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
    objectName: "rowForget"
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
    TapHandler { id: closeTap; gesturePolicy: TapHandler.ReleaseWithinBounds; onTapped: root.forget() }
  }
}
