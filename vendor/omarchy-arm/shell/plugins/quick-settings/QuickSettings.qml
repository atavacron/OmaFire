import QtQuick 6.11
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Ui

// Quick settings for a touch tablet (omarchy-mobile idea 6): a sheet under the bar with
// brightness and volume sliders, toggle tiles and lock / settings / power. Opened by a swipe
// down from the top edge (hyprgrass, sunstone-tablet.lua) and the bar's quick-settings button:
// `omarchy-shell shell toggle omarchy.quick-settings '{}'`; `{"menu":"<id>"}` opens that menu's
// tiles, `{"page":"notifications"}` the notification shade, `{"page":"recents"}` the open
// windows. A tap outside, Escape or a swipe up on the sheet closes it.
Item {
  id: root

  property var shell: null
  property var manifest: null
  property bool opened: false
  OnScreenKeyboard { id: osk }
  onOpenedChanged: if (!opened) osk.hide()

  // `{"menu":"<id>"}` opens straight onto that menu's tiles (a bar button or bind for Apps,
  // say); `{}` opens the quick page.
  function open(payloadJson) {
    var payload = ({})
    try { payload = JSON.parse(payloadJson || "{}") } catch (e) { payload = ({}) }
    root.opened = true
    if (payload && payload.menu) sheet.openMenu(String(payload.menu))
    else if (payload && payload.page === "notifications") sheet.openShade()
    else if (payload && payload.page === "recents") sheet.openRecents()
    Qt.callLater(function() { if (root.opened) keys.forceActiveFocus() })
  }

  function close() {
    root.opened = false
  }

  function dismiss() {
    root.close()
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "omarchy.quick-settings")
  }

  function summon(plugin) {
    root.dismiss()
    Quickshell.execDetached(["bash", "-c", "sleep 0.15; omarchy-shell shell summon " + plugin + " '{}'"])
  }

  PanelWindow {
    id: panel
    visible: root.opened
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "omarchy-quick-settings"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: osk.focusMode(WlrKeyboardFocus.Exclusive)
    exclusionMode: ExclusionMode.Ignore
    // The sheet ends above the on-screen keyboard while the search line uses it.
    margins.bottom: osk.inset

    Rectangle {
      anchors.fill: parent
      color: Color.background
      opacity: 0.45
    }

    // A tap outside the card closes the sheet. A passive tap handler over the whole window
    // rather than a MouseArea under the card: a MouseArea taking the press kept the cards'
    // own tap handlers from firing (the recents cards, 2026-10-31), and the card's lists
    // still need to scroll.
    TapHandler {
      gesturePolicy: TapHandler.DragThreshold
      onTapped: function(eventPoint) {
        var p = card.mapFromItem(null, eventPoint.scenePosition.x, eventPoint.scenePosition.y)
        var inside = p.x >= 0 && p.y >= 0 && p.x <= card.width && p.y <= card.height
        if (!inside) root.dismiss()
        else keys.forceActiveFocus()
      }
    }

    Item {
      id: keys
      focus: true
      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Backspace) {
          if (!sheet.back()) root.dismiss()
          event.accepted = true
        }
      }
    }

    BorderSurface {
      id: card
      width: Math.min(Style.space(760), panel.width - Style.space(24))
      anchors.horizontalCenter: parent.horizontalCenter
      // Under the bar, with a little air; the card is as tall as its content.
      y: Style.space(40) + swipeOffset
      height: sheet.implicitHeight + card.contentTopInset + card.contentBottomInset
      radius: Style.cornerRadius
      color: Color.popups.background
      borderSpec: Border.surfaceSpec("popups", "border", Color.popups.border, Math.max(1, Style.space(2)))
      padding: Style.space(16)

      // Swipe up on the sheet closes it; the card follows the finger upwards. A swipe right
      // on a menu page goes back a level, as in the list menu.
      property real swipeOffset: 0
      property real swipeX: 0
      transform: Translate { x: card.swipeX }
      DragHandler {
        target: null
        dragThreshold: Style.space(12)
        onActiveChanged: {
          if (active) return
          var up = card.swipeOffset < -Style.space(60) || centroid.velocity.y < -Style.space(900)
          var right = sheet.page === "menu" && (card.swipeX * 2 >= Math.max(Style.space(64), card.width * 0.25) || centroid.velocity.x > Style.space(900))
          if (up) root.dismiss()
          else if (right) sheet.back()
          card.swipeOffset = 0
          card.swipeX = 0
        }
        onActiveTranslationChanged: {
          if (!active) return
          // Whichever way the finger mostly goes.
          if (Math.abs(activeTranslation.y) >= Math.abs(activeTranslation.x)) { card.swipeOffset = Math.min(0, activeTranslation.y); card.swipeX = 0 }
          else { card.swipeX = sheet.page === "menu" ? Math.max(0, activeTranslation.x) / 2 : 0; card.swipeOffset = 0 }
        }
      }

      Sheet {
        id: sheet
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        opened: root.opened
        shell: root.shell
        osk: osk
        maxHeight: panel.height - card.y - card.contentTopInset - card.contentBottomInset - Style.space(12)
        onHideRequested: root.dismiss()
        onSummonRequested: function(plugin) { root.summon(plugin) }
      }
    }
  }
}
