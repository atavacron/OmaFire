import QtQuick
import Quickshell
import qs.Commons

// The quick-settings Sheet loads without a compositor, lays out its eight tiles, and reads the
// state probe's key=value lines into the tiles' active/available/status.
ShellRoot {
  id: root

  readonly property string resultPath: Quickshell.env("OMARCHY_QML_TEST_RESULT")
  readonly property string rootPath: Quickshell.env("OMARCHY_PATH")
  property var failures: []

  function fail(message) { failures.push(String(message)) }
  function assertTrue(condition, message) { if (!condition) fail(message) }
  function shellQuote(value) { return "'" + String(value).replace(/'/g, "'\\''") + "'" }
  function writeResult() {
    var payload = JSON.stringify({ ok: failures.length === 0, failures: failures })
    if (resultPath)
      Quickshell.execDetached(["bash", "-lc", "printf '%s' " + shellQuote(payload) + " > " + shellQuote(resultPath)])
  }
  function findChild(item, name) {
    if (!item) return null
    if (item.objectName === name) return item
    for (var i = 0; i < item.children.length; i++) {
      var found = findChild(item.children[i], name)
      if (found) return found
    }
    return null
  }

  Item { id: host; width: 700; height: 600 }

  Timer {
    interval: 1
    running: true
    repeat: false
    onTriggered: {
      try {
        var component = Qt.createComponent("file://" + root.rootPath + "/shell/plugins/quick-settings/Sheet.qml", Component.PreferSynchronous)
        if (component.status !== Component.Ready) {
          root.fail("Sheet failed to load: " + component.errorString())
          return
        }
        var sheet = component.createObject(host, { width: 700 })
        if (!sheet) {
          root.fail("Sheet failed to instantiate: " + component.errorString())
          return
        }
        // The pages are Columns, whose implicit height lands after a layout pass.
        root.sheet = sheet
        settle.start()
        return
      } catch (error) {
        root.fail("quick settings fixture threw: " + error)
        root.writeResult()
      }
    }
  }

  property var sheet: null
  Timer {
    id: settle
    interval: 250
    onTriggered: root.check()
  }

  function check() {
      var sheet = root.sheet
      try {
        root.assertTrue(sheet.implicitHeight > 200, "the sheet has a height from its content, got " + sheet.implicitHeight)
        var grid = root.findChild(sheet, "tileGrid")
        root.assertTrue(grid !== null && grid.columns === 4, "a 700 px sheet lays the tiles out in four columns, got " + (grid ? grid.columns : "?"))
        var ids = ["wifi", "bluetooth", "rotation", "stayawake", "dnd", "nightlight", "osk", "screenshot"]
        for (var i = 0; i < ids.length; i++)
          root.assertTrue(root.findChild(sheet, "tile-" + ids[i]) !== null, "tile " + ids[i] + " exists")

        sheet.parseProbe("rotation=on\nstayawake=off\nnightlight=off\ndnd=on\nosk=none\n")
        var rotation = root.findChild(sheet, "tile-rotation")
        root.assertTrue(rotation.active && rotation.available && rotation.status === "Locked", "rotation=on reads as an active Locked tile, got " + rotation.active + "/" + rotation.available + "/" + rotation.status)
        var dnd = root.findChild(sheet, "tile-dnd")
        root.assertTrue(dnd.active && dnd.status === "On", "dnd=on reads as active, got " + dnd.active + "/" + dnd.status)
        var osk = root.findChild(sheet, "tile-osk")
        root.assertTrue(!osk.available && osk.status === "Not available", "osk=none reads as unavailable, got " + osk.available + "/" + osk.status)
        var awake = root.findChild(sheet, "tile-stayawake")
        root.assertTrue(!awake.active && awake.available && awake.status === "Off", "stayawake=off reads as an available Off tile")

        var shot = root.findChild(sheet, "tile-screenshot")
        root.assertTrue(shot.available && !shot.active, "the screenshot tile is an action, never active")

        // The notification shade: rows injected as the service would answer them.
        root.assertTrue(root.findChild(sheet, "shadeChip") !== null && root.findChild(sheet, "recentsChip") !== null, "the quick page has the Notifications and Windows chips")
        sheet.openShade()
        root.assertTrue(sheet.page === "notifications", "the chip opens the shade, got " + sheet.page)
        sheet.showShadeRows(JSON.stringify({ loading: false, rows: [
          { file: "1793497419011-2.json", live: true, app: "uwsm-app", summary: "App failure", body: "Command not found", glyph: "", hasAction: false, urgency: 2, timestamp: Date.now() - 120000 },
          { file: "1793490447498-1.json", live: false, app: "omarchy-action", summary: "Recording saved", body: "Tap to open", glyph: "", hasAction: true, urgency: 1, timestamp: Date.now() - 7200000 }
        ] }))
        root.assertTrue(sheet.shadeRows.length === 2 && sheet.shadeCount === 2, "two notifications become two rows, got " + sheet.shadeRows.length)
        var urgentRow = root.findChild(sheet, "shade-1793497419011-2.json")
        root.assertTrue(urgentRow !== null && urgentRow.urgent && urgentRow.live, "a critical live toast is marked urgent and live")
        root.assertTrue(urgentRow.when === "2 min", "the row says how long ago, got " + urgentRow.when)
        root.assertTrue(root.findChild(sheet, "shadeClear").visible, "Clear all shows when there are rows")
        sheet.shadeForget({ file: "1793497419011-2.json" })
        root.assertTrue(sheet.shadeRows.length === 1 && root.findChild(sheet, "shade-1793497419011-2.json") === null, "forgetting a row removes it from the list")
        sheet.shadeClear()
        root.assertTrue(sheet.shadeRows.length === 0 && !root.findChild(sheet, "shadeClear").visible, "Clear all empties the shade")
        root.assertTrue(sheet.back() && sheet.page === "quick", "back from the shade returns to the quick page")

        sheet.openRecents()
        root.assertTrue(sheet.page === "recents" && root.findChild(sheet, "recentsGrid") !== null, "the Windows chip opens the recents page")
        root.assertTrue(sheet.back() && sheet.page === "quick", "back from recents returns to the quick page")

        // The menu page: rows injected as the menu plugin would answer them.
        root.assertTrue(sheet.page === "quick", "the sheet starts on the quick page")
        sheet.openMenu("root")
        root.assertTrue(sheet.page === "menu" && sheet.menuId === "root", "Menu opens the menu page at root, got " + sheet.page + "/" + sheet.menuId)
        sheet.showMenuRows(JSON.stringify({ menu: "root", title: "Go", loading: false, rows: [
          { itemId: "apps", kind: "menu", icon: "A", label: "Apps", target: "apps", childCount: 3, disabled: false },
          { itemId: "system", kind: "menu", icon: "S", label: "System", target: "system", childCount: 5, disabled: false },
          { itemId: "about", kind: "action", icon: "?", label: "About", action: "omarchy-launch-about", disabled: false }
        ] }))
        root.assertTrue(sheet.menuRows.length === 3, "three rows become three tiles, got " + sheet.menuRows.length)
        var appsTile = root.findChild(sheet, "menu-apps")
        var aboutTile = root.findChild(sheet, "menu-about")
        root.assertTrue(appsTile !== null && appsTile.submenu, "a menu row's tile shows a chevron")
        root.assertTrue(aboutTile !== null && !aboutTile.submenu, "an action row's tile has no chevron")
        root.assertTrue(root.findChild(sheet, "menuTitle").text === "Go", "the header shows the menu's title, got " + root.findChild(sheet, "menuTitle").text)
        root.assertTrue(sheet.implicitHeight > 0 && sheet.implicitHeight < 600, "the menu page sizes to its rows, got " + sheet.implicitHeight)

        // A search: deeper rows carry their path; back clears the search before going up.
        sheet.searchText = "net"
        sheet.showMenuRows(JSON.stringify({ menu: "root", title: "Go", loading: false, rows: [
          { itemId: "setup.network", kind: "menu", icon: "N", label: "Network", target: "setup.network", childCount: 2, detail: "Setup", section: "drilldown", disabled: false }
        ] }))
        var netTile = root.findChild(sheet, "menu-setup.network")
        root.assertTrue(netTile !== null && netTile.detail === "Setup", "a deeper search hit shows its path, got " + (netTile ? netTile.detail : "none"))
        root.assertTrue(root.findChild(sheet, "menuSearch") !== null, "the menu page has a search line")
        root.assertTrue(sheet.back() && sheet.page === "menu" && sheet.searchText === "", "back clears the search first, got " + sheet.page + "/'" + sheet.searchText + "'")
        sheet.showMenuRows(JSON.stringify({ menu: "root", title: "Go", loading: false, rows: [
          { itemId: "apps", kind: "menu", icon: "A", label: "Apps", target: "apps", childCount: 3, disabled: false },
          { itemId: "system", kind: "menu", icon: "S", label: "System", target: "system", childCount: 5, disabled: false },
          { itemId: "about", kind: "action", icon: "?", label: "About", action: "omarchy-launch-about", disabled: false }
        ] }))

        // Drill in (no shell here, so rows come back empty), then back twice to the quick page.
        sheet.menuRowTapped({ itemId: "system", kind: "menu", target: "system", childCount: 5 })
        root.assertTrue(sheet.menuId === "system" && sheet.menuStack.length === 1, "a submenu tile drills in, got " + sheet.menuId + "/" + sheet.menuStack.length)
        root.assertTrue(sheet.back() && sheet.menuId === "root" && sheet.page === "menu", "back goes up one level")
        root.assertTrue(sheet.back() && sheet.page === "quick", "back from the first menu returns to the quick page")
        root.assertTrue(!sheet.back(), "back on the quick page is not handled (the window closes)")

        sheet.destroy()
      } catch (error) {
        root.fail("quick settings fixture threw: " + error)
      } finally {
        root.writeResult()
      }
  }
}
