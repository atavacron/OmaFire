import QtQuick 6.11
import Quickshell
import Quickshell.Services.UPower
import qs.Commons

// The lock's glance, as a phone's lock screen opens: the time, the date, the battery and the
// newest notifications over the blurred wallpaper. A swipe up anywhere, a tap on the hint or a
// typed key moves to the PIN pad (LockView); the Service brings the glance back whenever the
// lock is taken, the screen goes dark or lights up, and after a while without input. A tap on
// a notification does nothing (the session is locked); nothing here runs anything.
Item {
  id: root

  property color foreground: Color.lock.text
  property color dim: Color.lock.placeholder
  // Rows as the notifications service's touchList answers them (summary, app, body,
  // timestamp, urgency, live); LockView feeds them.
  property var rows: []
  readonly property int maxCards: 3
  readonly property var shownRows: rows.slice(0, maxCards)
  readonly property int moreCount: Math.max(0, rows.length - shownRows.length)

  signal dismissRequested()

  SystemClock { id: clock; precision: SystemClock.Minutes }
  readonly property var battery: UPower.displayDevice
  readonly property bool batteryPresent: battery !== null && battery !== undefined && battery.isPresent
  readonly property int batteryPercent: batteryPresent ? Math.round(battery.percentage * 100) : 0
  readonly property bool charging: batteryPresent && !UPower.onBattery

  function timeAgo(ts) {
    var s = Math.max(0, Math.round((Date.now() - ts) / 1000))
    if (s < 60) return "now"
    if (s < 3600) return Math.floor(s / 60) + " min"
    if (s < 86400) return Math.floor(s / 3600) + " h"
    return Qt.formatDateTime(new Date(ts), "ddd")
  }

  // A tap anywhere moves on to the pad as well: on a session-lock surface a finger's motion
  // does not always reach a drag handler, and a tap always does.
  TapHandler {
    gesturePolicy: TapHandler.ReleaseWithinBounds
    onTapped: root.dismissRequested()
  }

  // The swipe up: a clear drag or a flick, from anywhere.
  DragHandler {
    id: swipe
    target: null
    xAxis.enabled: false
    dragThreshold: Style.space(12)
    onActiveChanged: {
      if (active) return
      if (activeTranslation.y < -root.height * 0.08 || centroid.velocity.y < -Style.space(900)) root.dismissRequested()
    }
  }

  Column {
    id: top
    anchors.top: parent.top
    anchors.topMargin: Math.round(parent.height * 0.1)
    anchors.horizontalCenter: parent.horizontalCenter
    spacing: Style.space(4)

    Text {
      objectName: "glanceTime"
      anchors.horizontalCenter: parent.horizontalCenter
      textFormat: Text.PlainText
      text: Qt.formatTime(clock.date, "HH:mm")
      color: root.foreground
      font.family: Style.font.family
      font.pixelSize: Math.round(Style.font.heading * 4.5)
      font.bold: true
    }
    Text {
      anchors.horizontalCenter: parent.horizontalCenter
      textFormat: Text.PlainText
      text: Qt.formatDate(clock.date, "dddd d MMMM")
      color: root.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.heading
    }
    Text {
      objectName: "glanceBattery"
      anchors.horizontalCenter: parent.horizontalCenter
      visible: root.batteryPresent
      textFormat: Text.PlainText
      text: (root.charging ? "󰂄 " : "󰁹 ") + root.batteryPercent + "%"
      color: root.dim
      font.family: Style.font.family
      font.pixelSize: Style.font.title
    }
  }

  Column {
    id: cards
    objectName: "glanceCards"
    anchors.top: top.bottom
    anchors.topMargin: Style.space(28)
    anchors.horizontalCenter: parent.horizontalCenter
    width: Math.min(Style.space(520), parent.width - Style.space(48))
    spacing: Style.space(8)

    Repeater {
      model: root.shownRows
      delegate: Rectangle {
        required property var modelData
        objectName: "glance-" + (modelData.file || "")
        width: cards.width
        height: cardColumn.implicitHeight + Style.space(20)
        radius: Style.cornerRadius
        color: Color.lock.background
        border.width: 1
        border.color: modelData.urgency === 2 ? Color.urgent : Color.lock.border
        Column {
          id: cardColumn
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.margins: Style.space(14)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(2)
          Row {
            width: parent.width
            spacing: Style.space(8)
            Text {
              width: parent.width - ageText.width - parent.spacing
              textFormat: Text.PlainText
              text: String(modelData.summary || modelData.app || "")
              color: root.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.subtitle
              font.bold: true
              elide: Text.ElideRight
            }
            Text {
              id: ageText
              textFormat: Text.PlainText
              text: root.timeAgo(Number(modelData.timestamp || 0))
              color: root.dim
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }
          }
          Text {
            width: parent.width
            visible: text !== ""
            textFormat: Text.PlainText
            text: String(modelData.body || "")
            color: root.dim
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
            maximumLineCount: 2
            wrapMode: Text.WordWrap
          }
        }
      }
    }

    Text {
      objectName: "glanceMore"
      visible: root.moreCount > 0
      anchors.horizontalCenter: parent.horizontalCenter
      textFormat: Text.PlainText
      text: root.moreCount + " more"
      color: root.dim
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
    }
  }

  // The hint at the bottom; a tap on it moves to the pad too.
  Text {
    id: hint
    objectName: "glanceHint"
    anchors.bottom: parent.bottom
    anchors.bottomMargin: Style.space(28)
    anchors.horizontalCenter: parent.horizontalCenter
    textFormat: Text.PlainText
    text: "󰁝  Swipe up to unlock"
    color: root.dim
    font.family: Style.font.family
    font.pixelSize: Style.font.title
    TapHandler {
      gesturePolicy: TapHandler.ReleaseWithinBounds
      onTapped: root.dismissRequested()
    }
  }
}
