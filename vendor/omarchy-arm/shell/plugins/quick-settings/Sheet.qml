import QtQuick 6.11
import Quickshell
import Quickshell.Io
import Quickshell.Bluetooth
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.Commons
import qs.Ui

// The quick-settings sheet's content: brightness and volume sliders, a grid of toggle tiles,
// and lock / settings / power along the bottom. An Item on its own so QuickSettings.qml can
// put it in an overlay and a test can load it without a compositor. Tiles with a Quickshell
// service (Wi-Fi, Bluetooth, volume) read it; the rest read omarchy-quick-settings-state, which
// is re-run after every action and every few seconds while the sheet is up.
Item {
  id: root

  property bool opened: false
  // The shell (for the menu bridge) and the room the window gives a menu page.
  property var shell: null
  property real maxHeight: 10000
  // As tall as the page. The menu page scrolls within what the window allows; the quick page
  // needs about 440 px of height plus the bar (it fits a 600 px tablet in landscape).
  implicitHeight: root.page === "menu" ? Math.min(root.maxHeight, menuPage.implicitHeight)
    : root.page === "notifications" ? Math.min(root.maxHeight, shadePage.implicitHeight)
    : root.page === "recents" ? Math.min(root.maxHeight, recentsPage.implicitHeight)
    : quickPage.implicitHeight
  // "hide" closes the sheet; "summon" opens another shell surface (the sheet closes first).
  signal hideRequested()
  signal summonRequested(string plugin)

  // ---- notification shade: the toasts on screen and the history, from the notifications
  // service (touchList / touchActivate / touchForget / touchClear), newest first.
  property var shadeRows: []
  property bool shadeLoading: false
  property int shadePolls: 0
  readonly property int shadeCount: shadeRows.length

  function notifications() {
    return root.shell && typeof root.shell.serviceFor === "function" ? root.shell.serviceFor("omarchy.notifications") : null
  }
  function shadeCall(method, payload) {
    var svc = root.notifications()
    if (!svc || typeof svc[method] !== "function") return ""
    try { return String(svc[method](JSON.stringify(payload || {})) || "") } catch (e) { return "" }
  }
  function showShadeRows(json) {
    var data = null
    try { data = JSON.parse(json) } catch (e) { data = null }
    if (!data || !data.rows) { root.shadeRows = []; root.shadeLoading = false; return }
    root.shadeRows = data.rows
    root.shadeLoading = data.loading === true
    if (root.shadeLoading && root.shadePolls < 20) { root.shadePolls += 1; shadePoll.restart() }
  }
  function loadShade(refresh) {
    root.shadePolls = 0
    root.showShadeRows(root.shadeCall("touchList", { refresh: refresh === true }))
  }
  Timer {
    id: shadePoll
    interval: 250
    onTriggered: root.showShadeRows(root.shadeCall("touchList", {}))
  }
  function shadeRowTapped(row) {
    if (!row) return
    if (row.hasAction) { root.shadeCall("touchActivate", { file: row.file }); root.hideRequested(); return }
    root.shadeForget(row)
  }
  function shadeForget(row) {
    root.shadeCall("touchForget", { file: row.file })
    var kept = []
    for (var i = 0; i < root.shadeRows.length; i++) if (root.shadeRows[i].file !== row.file) kept.push(root.shadeRows[i])
    root.shadeRows = kept
  }
  function shadeClear() {
    root.shadeCall("touchClear", {})
    root.shadeRows = []
  }
  function timeAgo(ts) {
    var s = Math.max(0, Math.round((Date.now() - ts) / 1000))
    if (s < 60) return "now"
    if (s < 3600) return Math.floor(s / 60) + " min"
    if (s < 86400) return Math.floor(s / 3600) + " h"
    return Qt.formatDateTime(new Date(ts), "ddd d MMM")
  }

  // ---- recents: every open window, from the toplevel manager (as the close button).
  // Switching: the focus goes through Hyprland by the window's address (hl.dsp.focus), from a
  // detached command that waits a moment: the sheet closes and is unloaded at once (keepLoaded
  // is off, so no timer here would fire), and focusing before the sheet is gone lets the
  // compositor hand focus back to the window it had. The address comes from Hyprland's own
  // toplevel list, matched to the Wayland toplevel the card holds; without one the toplevel
  // protocol's activate is tried.
  function addressOf(toplevel) {
    var list = Hyprland.toplevels ? Hyprland.toplevels.values : []
    for (var i = 0; i < list.length; i++)
      if (list[i] && list[i].wayland === toplevel) {
        // Quickshell gives the bare hex; Hyprland's window selector wants "address:0x…".
        var a = String(list[i].address || "")
        return a === "" ? "" : (a.indexOf("0x") === 0 ? a : "0x" + a)
      }
    return ""
  }
  function switchTo(toplevel) {
    if (!toplevel) return
    var address = root.addressOf(toplevel)
    if (address) Quickshell.execDetached(["bash", "-c", "sleep 0.3; hyprctl eval 'hl.dispatch(hl.dsp.focus({ window = \"address:" + address + "\" }))'"])
    else { try { toplevel.activate() } catch (e) {} }
    root.hideRequested()
  }
  readonly property var toplevels: ToplevelManager.toplevels ? ToplevelManager.toplevels.values : []
  readonly property int recentsCount: toplevels.length
  function appName(appId) {
    if (!root.shell || !root.shell.appLibrary) return appId
    try {
      var entries = root.shell.appLibrary.sortedEntries("")
      var want = String(appId || "").toLowerCase()
      for (var i = 0; i < entries.length; i++) {
        var e = entries[i].entry
        if (e && String(e.id || "").toLowerCase() === want) return root.shell.appLibrary.entryName(e)
      }
    } catch (e) {}
    return appId
  }
  function appIconSource(appId) {
    if (!root.shell || !root.shell.appLibrary) return ""
    try {
      var entries = root.shell.appLibrary.sortedEntries("")
      var want = String(appId || "").toLowerCase()
      for (var i = 0; i < entries.length; i++) {
        var e = entries[i].entry
        if (e && String(e.id || "").toLowerCase() === want) return String(root.shell.appLibrary.iconSource(e.icon) || "")
      }
    } catch (e) {}
    return String(root.shell.appLibrary.iconSource(appId) || "")
  }

  // ---- pages: "quick" (sliders and tiles), "menu" (Omarchy's menu tree as tiles),
  // "notifications" (the shade) or "recents" (open windows).
  // The menu page asks the menu plugin for one menu's rows (touchRows) and runs rows through
  // it too (touchActivate), so guards, providers and actions are the menu's own.
  property string page: "quick"
  property var menuStack: []
  property string menuId: ""
  property string menuTitle: ""
  property var menuRows: []
  property bool menuLoading: false
  property int menuPolls: 0
  // The search line's text; rows then come from the menu's search below this menu.
  property string searchText: ""
  // The window's keyboard helper, so the field can call the on-screen keyboard up.
  property var osk: null

  function menuCall(method, payload) {
    if (!root.shell || typeof root.shell.callIfLoaded !== "function") return ""
    return String(root.shell.callIfLoaded("omarchy.menu", method, JSON.stringify(payload)) || "")
  }

  function showMenuRows(json) {
    var data = null
    try { data = JSON.parse(json) } catch (e) { data = null }
    if (!data || !data.rows) { root.menuRows = []; root.menuLoading = false; return }
    root.menuId = String(data.menu || root.menuId)
    root.menuTitle = String(data.title || "")
    root.menuRows = data.rows
    root.menuLoading = data.loading === true
    if (root.menuLoading && root.menuPolls < 20) { root.menuPolls += 1; menuPoll.restart() }
  }

  function loadMenu(id, refresh) {
    root.menuPolls = 0
    var answer = root.menuCall("touchRows", { menu: id, refresh: refresh === true, query: root.searchText })
    if (answer === "" || answer === "unknown" || answer === "error") { root.menuRows = []; root.menuLoading = false; return }
    root.showMenuRows(answer)
  }

  Timer {
    id: menuPoll
    interval: 300
    onTriggered: if (root.page === "menu") root.showMenuRows(root.menuCall("touchRows", { menu: root.menuId, query: root.searchText }))
  }

  // Typing re-asks after a short pause.
  Timer {
    id: searchDebounce
    interval: 120
    onTriggered: if (root.page === "menu") root.loadMenu(root.menuId, false)
  }
  onSearchTextChanged: searchDebounce.restart()

  function clearSearch() {
    if (searchField.text !== "") searchField.text = ""
    root.searchText = ""
    if (root.osk) root.osk.hide()
  }

  function openShade() {
    root.clearSearch()
    root.page = "notifications"
    root.loadShade(true)
  }

  function openRecents() {
    root.clearSearch()
    root.page = "recents"
  }

  function openMenu(id) {
    if (root.page === "menu" && root.menuId) root.menuStack = root.menuStack.concat([root.menuId])
    root.clearSearch()
    root.page = "menu"
    root.menuId = id
    root.menuTitle = ""
    root.menuRows = []
    root.loadMenu(id, root.menuStack.length === 0)
    menuFlick.contentY = 0
  }

  // One level up; from the first menu back to the quick page. Returns false at the quick page.
  function back() {
    if (root.page === "notifications" || root.page === "recents") { root.page = "quick"; return true }
    if (root.page !== "menu") return false
    // A search in progress clears first; the next back goes up.
    if (root.searchText !== "") { root.clearSearch(); return true }
    if (root.menuStack.length > 0) {
      var id = root.menuStack[root.menuStack.length - 1]
      root.menuStack = root.menuStack.slice(0, -1)
      root.menuId = id
      root.menuRows = []
      root.loadMenu(id, false)
    } else {
      root.page = "quick"
      root.menuId = ""
      root.menuRows = []
    }
    menuFlick.contentY = 0
    return true
  }

  function menuRowTapped(row) {
    if (!row || row.disabled) return
    if (row.kind === "menu" || row.kind === "link" || (row.childCount || 0) > 0) {
      root.openMenu(row.target || row.itemId)
      return
    }
    // Run first, close second: closing unloads this sheet (keepLoaded is off), and nothing
    // after the hide would run.
    root.menuCall("touchActivate", { itemId: row.itemId })
    root.hideRequested()
  }

  property color background: Color.popups.background
  property color foreground: Color.popups.text
  property color accent: Color.accent
  readonly property string fontFamily: Style.font.family

  // ---- probed state (omarchy-quick-settings-state): "on", "off" or "none"
  property var probe: ({})
  function probed(key) { return String(root.probe[key] || "none") }
  function parseProbe(text) {
    var next = {}
    var lines = String(text || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var eq = lines[i].indexOf("=")
      if (eq > 0) next[lines[i].slice(0, eq).trim()] = lines[i].slice(eq + 1).trim()
    }
    root.probe = next
  }
  function refresh() {
    if (!probeProc.running) probeProc.running = true
    if (!brightnessProc.running) brightnessProc.running = true
  }

  Process {
    id: probeProc
    command: ["omarchy-quick-settings-state"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.parseProbe(text) }
  }

  Timer {
    interval: 3000
    repeat: true
    running: root.opened
    onTriggered: root.refresh()
  }

  // An action, then a fresh probe once it has had a moment.
  function run(args) {
    actionProc.command = args
    actionProc.running = true
  }
  Process {
    id: actionProc
    onExited: refreshSoon.restart()
  }
  Timer {
    id: refreshSoon
    interval: 350
    onTriggered: root.refresh()
  }

  // ---- brightness (brightnessctl; sunstone-autobrightness follows the light sensor)
  readonly property string backlight: "lcd-backlight"
  property real brightness: 0
  property bool brightnessAvailable: false
  property bool brightnessAuto: false
  property bool brightnessDragging: false
  property int pendingBrightness: -1

  Process {
    id: brightnessProc
    command: ["bash", "-c", "d=$(omarchy-hw-display 2>/dev/null || echo " + root.backlight + "); echo $(brightnessctl -d \"$d\" get 2>/dev/null) $(brightnessctl -d \"$d\" max 2>/dev/null) $(sunstone-autobrightness status 2>/dev/null || echo none)"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parts = String(text || "").trim().split(/\s+/)
        var cur = parseInt(parts[0], 10), max = parseInt(parts[1], 10)
        root.brightnessAvailable = isFinite(cur) && isFinite(max) && max > 0
        if (root.brightnessAvailable && !root.brightnessDragging) root.brightness = cur / max
        root.brightnessAuto = parts[2] === "unlocked"
      }
    }
  }

  function setBrightness(value) {
    var p = Math.max(1, Math.min(100, Math.round(value * 100)))
    root.brightness = p / 100
    root.brightnessAuto = false
    root.pendingBrightness = p
    if (!brightnessSetProc.running) flushBrightness()
  }
  function flushBrightness() {
    if (root.pendingBrightness < 0) return
    var p = root.pendingBrightness
    root.pendingBrightness = -1
    brightnessSetProc.command = ["bash", "-c", "command -v sunstone-autobrightness >/dev/null && sunstone-autobrightness lock; d=$(omarchy-hw-display 2>/dev/null || echo " + root.backlight + "); brightnessctl -q -d \"$d\" set " + p + "%"]
    brightnessSetProc.running = true
  }
  Process {
    id: brightnessSetProc
    onExited: root.flushBrightness()
  }

  // ---- volume (Pipewire, as the audio panel)
  readonly property var sink: Pipewire.defaultAudioSink
  PwObjectTracker { objects: root.sink ? [root.sink] : [] }
  readonly property bool volumeAvailable: root.sink !== null && root.sink !== undefined && root.sink.audio !== null
  readonly property real volume: volumeAvailable ? Math.min(1, root.sink.audio.volume) : 0
  readonly property bool muted: volumeAvailable ? root.sink.audio.muted : false
  function setVolume(value) {
    if (!root.volumeAvailable) return
    root.sink.audio.muted = false
    root.sink.audio.volume = Math.max(0, Math.min(1, value))
  }

  // ---- Wi-Fi and Bluetooth (Quickshell services, as the panels)
  readonly property var wifiDevice: {
    var devices = Networking.devices ? Networking.devices.values : []
    for (var i = 0; i < devices.length; i++)
      if (devices[i] && devices[i].type === DeviceType.Wifi) return devices[i]
    return null
  }
  readonly property string wifiName: {
    var nets = root.wifiDevice && root.wifiDevice.networks ? root.wifiDevice.networks.values : []
    for (var i = 0; i < nets.length; i++)
      if (nets[i] && nets[i].connected) return nets[i].name
    return ""
  }
  readonly property var adapter: Bluetooth.defaultAdapter


  // ---- tiles
  readonly property var tiles: [
    { id: "wifi", icon: "WIFI", label: "Wi-Fi", details: true },
    { id: "bluetooth", icon: "BT", label: "Bluetooth", details: true },
    { id: "rotation", icon: "ROT", label: "Rotation lock" },
    { id: "stayawake", icon: "AWAKE", label: "Stay awake" },
    { id: "dnd", icon: "DND", label: "Do not disturb" },
    { id: "nightlight", icon: "NIGHT", label: "Night light" },
    { id: "osk", icon: "KBD", label: "Keyboard" },
    { id: "screenshot", icon: "SHOT", label: "Screenshot" }
  ]
  readonly property var glyphs: ({
    WIFI: "󰖩", BT: "󰂯", ROT: "󰴄", AWAKE: "󰅶", DND: "󰂛",
    NIGHT: "󰔎", KBD: "󰌌", SHOT: "󰹑", LOCK: "󰌾", GEAR: "󰒓",
    POWER: "󰐥", SUN: "󰃠", VOL: "󰕾", MUTE: "󰖁",
    APPS: "󰉅", MENU: "󰍜",
    BELL: "󰂚", WINDOWS: "󰖯"
  })

  function tileActive(id) {
    if (id === "wifi") return Networking.wifiEnabled
    if (id === "bluetooth") return root.adapter ? root.adapter.enabled : false
    if (id === "screenshot") return false
    return root.probed(id) === "on"
  }
  function tileAvailable(id) {
    if (id === "wifi") return root.wifiDevice !== null
    if (id === "bluetooth") return root.adapter !== null && root.adapter !== undefined
    if (id === "screenshot") return true
    return root.probed(id) !== "none"
  }
  function tileStatus(id) {
    if (id === "wifi") return !root.wifiDevice ? "No adapter" : !Networking.wifiEnabled ? "Off" : (root.wifiName || "Not connected")
    if (id === "bluetooth") return !root.adapter ? "No adapter" : (root.adapter.enabled ? "On" : "Off")
    if (id === "screenshot") return "Whole screen"
    var state = root.probed(id)
    if (state === "none") return "Not available"
    if (id === "rotation") return state === "on" ? "Locked" : "Follows the tablet"
    if (id === "osk") return state === "on" ? "Shown" : "Hidden"
    return state === "on" ? "On" : "Off"
  }
  function tileTapped(id) {
    if (id === "wifi") root.run(["nmcli", "radio", "wifi", Networking.wifiEnabled ? "off" : "on"])
    else if (id === "bluetooth") { if (root.adapter) root.adapter.enabled = !root.adapter.enabled }
    else if (id === "rotation") root.run(["sunstone-autorotate", "toggle"])
    else if (id === "stayawake") root.run(["omarchy-toggle-idle", "toggle"])
    else if (id === "dnd") root.run(["omarchy-toggle-notification-silencing"])
    else if (id === "nightlight") root.run(["omarchy-toggle-nightlight"])
    else if (id === "osk") { root.hideRequested(); Quickshell.execDetached(["sunstone-osk", "toggle"]) }
    else if (id === "screenshot") { root.hideRequested(); Quickshell.execDetached(["bash", "-c", "sleep 0.4; omarchy-capture-screenshot fullscreen"]) }
  }
  function tileDetails(id) {
    if (id === "wifi") root.summonRequested("omarchy.network")
    else if (id === "bluetooth") root.summonRequested("omarchy.bluetooth")
  }

  onOpenedChanged: {
    // The chips' counts want the rows before their page is opened.
    if (opened) { refresh(); loadShade(true); return }
    // Next time the sheet opens it starts on the quick page.
    root.clearSearch()
    root.page = "quick"
    root.menuStack = []
    root.menuId = ""
    root.menuRows = []
  }

  component BottomButton: BorderSurface {
    id: button
    property string icon: ""
    property string label: ""
    signal clicked()
    height: Math.max(44, Style.space(48))
    radius: Style.cornerRadius
    color: tap.pressed ? Style.pressedFillFor(root.foreground, root.accent) : Style.normalFillFor(root.foreground, root.accent)
    borderSpec: Border.controlSpec("normal", root.foreground, root.accent)
    Row {
      anchors.centerIn: parent
      spacing: Style.spacing.lg
      Text { textFormat: Text.PlainText; text: button.icon; color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.title; anchors.verticalCenter: parent.verticalCenter }
      Text { textFormat: Text.PlainText; text: button.label; color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.subtitle; font.bold: true; anchors.verticalCenter: parent.verticalCenter }
    }
    TapHandler { id: tap; gesturePolicy: TapHandler.ReleaseWithinBounds; onTapped: button.clicked() }
  }

  component PageHeader: Item {
    id: header
    property string title: ""
    property alias trailing: trailingSlot.data
    width: parent ? parent.width : 0
    height: Math.max(44, Style.space(44))

    MouseArea {
      id: headerBack
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.bottom: parent.bottom
      width: Math.max(44, Style.space(44))
      cursorShape: Qt.PointingHandCursor
      onClicked: root.back()
      Rectangle { anchors.fill: parent; radius: Style.cornerRadius; color: headerBack.pressed ? Style.pressedFillFor(root.foreground, root.accent) : "transparent" }
      Text { anchors.centerIn: parent; textFormat: Text.PlainText; text: "󰅁"; color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.heading }
    }
    Text {
      anchors.left: headerBack.right
      anchors.leftMargin: Style.spacing.lg
      anchors.right: trailingSlot.left
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: header.title
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.heading
      font.bold: true
      elide: Text.ElideRight
    }
    Row { id: trailingSlot; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; spacing: Style.spacing.lg }
  }

  // A chip on the quick page's top row: glyph, label and a count.
  component Chip: BorderSurface {
    id: chip
    property string icon: ""
    property string label: ""
    property int count: 0
    signal clicked()
    height: Math.max(44, Style.space(44))
    radius: Style.cornerRadius
    color: chipTap.pressed ? Style.pressedFillFor(root.foreground, root.accent) : Style.normalFillFor(root.foreground, root.accent)
    borderSpec: Border.controlSpec("normal", root.foreground, root.accent)
    Row {
      anchors.centerIn: parent
      spacing: Style.spacing.lg
      Text { textFormat: Text.PlainText; text: chip.icon; color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.title; anchors.verticalCenter: parent.verticalCenter }
      Text { textFormat: Text.PlainText; text: chip.label; color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.subtitle; font.bold: true; anchors.verticalCenter: parent.verticalCenter }
      Rectangle {
        visible: chip.count > 0
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(countText.implicitWidth + Style.space(12), Style.space(24))
        height: Style.space(22)
        radius: height / 2
        color: root.accent
        Text { id: countText; anchors.centerIn: parent; textFormat: Text.PlainText; text: String(chip.count); color: root.background; font.family: root.fontFamily; font.pixelSize: Style.font.caption; font.bold: true }
      }
    }
    TapHandler { id: chipTap; gesturePolicy: TapHandler.ReleaseWithinBounds; onTapped: chip.clicked() }
  }

  Column {
    id: quickPage
    anchors.fill: parent
    visible: root.page === "quick"
    spacing: Style.spacing.lg

    Row {
      width: parent.width
      spacing: Style.spacing.lg
      readonly property real each: (width - spacing) / 2
      Chip { objectName: "shadeChip"; width: parent.each; icon: root.glyphs.BELL; label: "Notifications"; count: root.shadeCount; onClicked: root.openShade() }
      Chip { objectName: "recentsChip"; width: parent.each; icon: root.glyphs.WINDOWS; label: "Windows"; count: root.recentsCount; onClicked: root.openRecents() }
    }

    SliderRow {
      objectName: "brightnessRow"
      width: parent.width
      icon: root.glyphs.SUN
      value: root.brightness
      available: root.brightnessAvailable
      unavailableText: "No backlight"
      foreground: root.foreground
      onMoved: function(value) { root.brightnessDragging = true; root.setBrightness(value) }
      onReleased: function(value) { root.setBrightness(value); root.brightnessDragging = false }
      // The glyph hands the backlight back to the light sensor.
      onIconClicked: root.run(["bash", "-c", "command -v sunstone-autobrightness >/dev/null && sunstone-autobrightness resume"])
    }

    SliderRow {
      objectName: "volumeRow"
      width: parent.width
      icon: root.muted ? root.glyphs.MUTE : root.glyphs.VOL
      value: root.volume
      available: root.volumeAvailable
      unavailableText: "No audio output"
      foreground: root.foreground
      onMoved: function(value) { root.setVolume(value) }
      onReleased: function(value) { root.setVolume(value) }
      onIconClicked: if (root.volumeAvailable) root.sink.audio.muted = !root.sink.audio.muted
    }

    Grid {
      id: grid
      objectName: "tileGrid"
      width: parent.width
      // Four across on a tablet's landscape screen (two rows), fewer on a narrow one.
      columns: width >= Style.space(560) ? 4 : (width >= Style.space(400) ? 3 : 2)
      columnSpacing: Style.spacing.lg
      rowSpacing: Style.spacing.lg

      Repeater {
        model: root.tiles
        delegate: Tile {
          required property var modelData
          objectName: "tile-" + modelData.id
          width: (grid.width - grid.columnSpacing * (grid.columns - 1)) / grid.columns
          icon: root.glyphs[modelData.icon] || ""
          label: modelData.label
          status: root.tileStatus(modelData.id)
          active: root.tileActive(modelData.id)
          available: root.tileAvailable(modelData.id)
          details: modelData.details === true
          foreground: root.foreground
          accent: root.accent
          onClicked: root.tileTapped(modelData.id)
          onDetailsRequested: root.tileDetails(modelData.id)
        }
      }
    }

    Row {
      width: parent.width
      spacing: Style.spacing.lg
      readonly property real each: (width - spacing * 3) / 4
      BottomButton { objectName: "lockButton"; width: parent.each; icon: root.glyphs.LOCK; label: "Lock"; onClicked: { root.hideRequested(); Quickshell.execDetached(["omarchy-system-lock"]) } }
      BottomButton { objectName: "appsButton"; width: parent.each; icon: root.glyphs.APPS; label: "Apps"; onClicked: root.openMenu("apps") }
      BottomButton { objectName: "menuButton"; width: parent.each; icon: root.glyphs.MENU; label: "Menu"; onClicked: root.openMenu("root") }
      BottomButton { objectName: "powerButton"; width: parent.each; icon: root.glyphs.POWER; label: "Power"; onClicked: root.openMenu("system") }
    }
  }

  // ---- the notification shade: one row per notification, newest first; tap runs its action
  // or takes it away, the x takes it away, Clear all takes them all.
  Column {
    id: shadePage
    objectName: "shadePage"
    anchors.fill: parent
    visible: root.page === "notifications"
    spacing: Style.spacing.lg

    PageHeader {
      title: "Notifications"
      trailing: [
        Button {
          objectName: "shadeClear"
          text: "Clear all"
          bordered: true
          visible: root.shadeRows.length > 0
          fontSize: Style.font.subtitle
          onClicked: root.shadeClear()
        }
      ]
    }

    Flickable {
      id: shadeFlick
      width: parent.width
      height: Math.max(Style.space(56), Math.min(shadeColumn.implicitHeight, root.maxHeight - y - Style.space(8)))
      contentWidth: width
      contentHeight: shadeColumn.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds

      Column {
        id: shadeColumn
        width: shadeFlick.width
        spacing: Style.spacing.lg

        Repeater {
          model: root.shadeRows
          delegate: NotificationRow {
            required property var modelData
            objectName: "shade-" + modelData.file
            width: shadeColumn.width
            app: modelData.app
            summary: modelData.summary
            body: modelData.body
            glyph: modelData.glyph
            appIconSource: modelData.appIcon && root.shell && root.shell.appLibrary ? String(root.shell.appLibrary.iconSource(modelData.appIcon) || "") : ""
            when: root.timeAgo(modelData.timestamp)
            live: modelData.live === true
            urgent: modelData.urgency === 2
            foreground: root.foreground
            accent: root.accent
            onClicked: root.shadeRowTapped(modelData)
            onForget: root.shadeForget(modelData)
          }
        }
      }

      Text {
        anchors.centerIn: parent
        visible: root.shadeRows.length === 0
        textFormat: Text.PlainText
        text: root.shadeLoading ? "Loading…" : "No notifications"
        color: Qt.darker(root.foreground, 1.4)
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }
    }
  }

  // ---- recents: every open window as a card; tap switches to it, the x closes it.
  Column {
    id: recentsPage
    objectName: "recentsPage"
    anchors.fill: parent
    visible: root.page === "recents"
    spacing: Style.spacing.lg

    PageHeader { title: "Windows" }

    Flickable {
      id: recentsFlick
      width: parent.width
      height: Math.max(Style.space(56), Math.min(recentsGrid.implicitHeight, root.maxHeight - y - Style.space(8)))
      contentWidth: width
      contentHeight: recentsGrid.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds

      Grid {
        id: recentsGrid
        objectName: "recentsGrid"
        width: recentsFlick.width
        columns: width >= Style.space(560) ? 2 : 1
        columnSpacing: Style.spacing.lg
        rowSpacing: Style.spacing.lg

        Repeater {
          model: root.toplevels
          delegate: WindowCard {
            required property var modelData
            width: (recentsGrid.width - recentsGrid.columnSpacing * (recentsGrid.columns - 1)) / recentsGrid.columns
            title: modelData ? String(modelData.title || "") : ""
            appLabel: modelData ? root.appName(modelData.appId) : ""
            appIconSource: modelData ? root.appIconSource(modelData.appId) : ""
            active: modelData ? modelData.activated === true : false
            foreground: root.foreground
            accent: root.accent
            onClicked: root.switchTo(modelData)
            onCloseRequested: if (modelData) modelData.close()
          }
        }
      }

      Text {
        anchors.centerIn: parent
        visible: root.toplevels.length === 0
        textFormat: Text.PlainText
        text: "No open windows"
        color: Qt.darker(root.foreground, 1.4)
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }
    }
  }

  // ---- the menu page: a header with the back chevron and the menu's title, then its rows as
  // tiles in a scrolling grid.
  Column {
    id: menuPage
    objectName: "menuPage"
    anchors.fill: parent
    visible: root.page === "menu"
    spacing: Style.spacing.lg

    Item {
      width: parent.width
      height: Math.max(44, Style.space(44))

      MouseArea {
        id: backButton
        objectName: "menuBack"
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: Math.max(44, Style.space(44))
        cursorShape: Qt.PointingHandCursor
        onClicked: root.back()
        Rectangle {
          anchors.fill: parent
          radius: Style.cornerRadius
          color: backButton.pressed ? Style.pressedFillFor(root.foreground, root.accent) : "transparent"
        }
        Text {
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: "󰅁"
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.heading
        }
      }

      Text {
        objectName: "menuTitle"
        anchors.left: backButton.right
        anchors.leftMargin: Style.spacing.lg
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: root.menuTitle || (root.menuId === "root" ? "Menu" : root.menuId)
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.heading
        font.bold: true
        elide: Text.ElideRight
      }
    }

    // Search: a tap brings the on-screen keyboard; the tiles narrow to what matches anywhere
    // below this menu, deeper rows with their path.
    TextField {
      id: searchField
      objectName: "menuSearch"
      width: parent.width
      placeholderText: "Search"
      font.pixelSize: Style.font.body
      verticalPadding: Style.space(8)
      onTextChanged: root.searchText = text
      onActiveFocusChanged: if (activeFocus && root.osk) root.osk.show()
      TapHandler {
        acceptedDevices: PointerDevice.TouchScreen
        onTapped: { searchField.forceActiveFocus(); if (root.osk) root.osk.show() }
      }
    }

    Flickable {
      id: menuFlick
      width: parent.width
      height: Math.max(Style.space(56), Math.min(menuGrid.implicitHeight, root.maxHeight - y - Style.space(8)))
      contentWidth: width
      contentHeight: menuGrid.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds

      Grid {
        id: menuGrid
        objectName: "menuGrid"
        width: menuFlick.width
        columns: width >= Style.space(560) ? 3 : 2
        columnSpacing: Style.spacing.lg
        rowSpacing: Style.spacing.lg

        Repeater {
          model: root.menuRows
          delegate: MenuTile {
            required property var modelData
            objectName: "menu-" + modelData.itemId
            width: (menuGrid.width - menuGrid.columnSpacing * (menuGrid.columns - 1)) / menuGrid.columns
            icon: modelData.icon || ""
            iconFont: modelData.iconFont || ""
            appIconSource: modelData.appIcon && root.shell && root.shell.appLibrary ? String(root.shell.appLibrary.iconSource(modelData.appIcon) || "") : ""
            label: modelData.label || ""
            // While searching, a row from deeper down shows where it lives.
            detail: root.searchText !== "" && String(modelData.detail || "") !== "" && String(modelData.detail) !== root.menuTitle ? String(modelData.detail) : ""
            submenu: modelData.kind === "menu" || modelData.kind === "link" || (modelData.childCount || 0) > 0
            disabled: modelData.disabled === true
            foreground: root.foreground
            accent: root.accent
            onClicked: root.menuRowTapped(modelData)
          }
        }
      }

      Text {
        anchors.centerIn: parent
        visible: root.menuRows.length === 0
        textFormat: Text.PlainText
        text: root.menuLoading ? "Loading…" : "Nothing here"
        color: Qt.darker(root.foreground, 1.4)
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }
    }
  }
}
