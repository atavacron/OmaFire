import Quickshell
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Wayland
import QtQuick
import qs.Commons
import qs.Ui

// First-boot setup for a tablet with no hardware keyboard (the sunstone port): a new password,
// Wi-Fi and the time zone, all by touch, with the on-screen keyboard for typing. Opened by
// `sunstone-setup` (at session start until setup has finished; Setup > Tablet setup any time).
// The root steps go through `sudo sunstone-setup-apply`, which works without a password only
// until setup has finished (/var/lib/sunstone/setup-done); afterwards the password step is left
// out and the time zone goes through timedatectl (polkit asks).
Item {
  id: root

  property var shell: null
  property var manifest: null

  property bool opened: false
  OnScreenKeyboard { id: osk }
  onOpenedChanged: if (!opened) osk.hide()

  readonly property string doneFile: "/var/lib/sunstone/setup-done"
  readonly property string passwordSetFile: "/var/lib/sunstone/setup-password-set"
  property bool setupDone: false
  property bool passwordSet: false

  // Pages: welcome, password, wifi, timezone, finished.
  property var pages: ["welcome", "password", "wifi", "timezone", "finished"]
  property int pageIndex: 0
  readonly property string page: pages[pageIndex]

  property string message: ""
  property bool busy: false

  property color background: Color.menu.background
  property color foreground: Color.menu.text
  property color accent: Color.accent
  property var borderSpec: Border.surfaceSpec("menu", "border", Color.menu.border, Math.max(1, Style.space(2)))
  property string fontFamily: Style.font.menuFamily
  readonly property int rowHeight: Style.space(44)

  function open(payloadJson) {
    root.pageIndex = 0
    root.message = ""
    root.busy = false
    passwordField.text = ""
    repeatField.text = ""
    root.wifiSsid = ""
    wifiPassword.text = ""
    zoneFilter.text = ""
    stateCheck.running = true
    zonesProcess.running = true
    root.opened = true
  }

  function close() {
    root.opened = false
    root.setWifiScan(false)
  }

  function dismiss() {
    root.close()
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "omarchy.tablet-setup")
  }

  // The password step only runs once, before setup has finished.
  function skipsPage(name) {
    return name === "password" && (root.setupDone || root.passwordSet)
  }

  function go(delta) {
    var next = root.pageIndex + delta
    while (next > 0 && next < root.pages.length - 1 && skipsPage(root.pages[next])) next += delta
    root.pageIndex = Math.max(0, Math.min(root.pages.length - 1, next))
    root.message = ""
    osk.hide()
    root.setWifiScan(root.page === "wifi")
  }

  Process {
    id: stateCheck
    command: ["sh", "-c", "test -e " + root.doneFile + " && echo done; test -e " + root.passwordSetFile + " && echo password; true"]
    stdout: StdioCollector {
      onStreamFinished: {
        root.setupDone = text.indexOf("done") >= 0
        root.passwordSet = text.indexOf("password") >= 0
      }
    }
  }

  // ---- password
  function submitPassword() {
    var pw = passwordField.text
    if (pw.length < 4) { root.message = "Use at least 4 characters."; return }
    if (pw.indexOf(":") >= 0) { root.message = "The password cannot contain ':'."; return }
    if (pw !== repeatField.text) { root.message = "The two passwords differ."; return }
    root.busy = true
    root.message = "Setting the password…"
    passwordProcess.secret = pw
    passwordProcess.running = true
  }

  Process {
    id: passwordProcess
    property string secret: ""
    command: ["sudo", "-n", "/usr/local/sbin/sunstone-setup-apply", "password"]
    stdinEnabled: true
    onStarted: {
      write(secret + "\n")
      secret = ""
    }
    stderr: StdioCollector { id: passwordErr }
    onExited: function(exitCode) {
      root.busy = false
      if (exitCode === 0) {
        root.passwordSet = true
        passwordField.text = ""
        repeatField.text = ""
        root.go(1)
      } else {
        root.message = "Could not set the password: " + (String(passwordErr.text).trim() || "exit " + exitCode)
      }
    }
  }

  // ---- wifi
  readonly property var wifiDevice: {
    var devices = Networking.devices ? Networking.devices.values : []
    for (var i = 0; i < devices.length; i++)
      if (devices[i] && devices[i].type === DeviceType.Wifi) return devices[i]
    return null
  }
  readonly property var wifiNetworks: {
    var nets = root.wifiDevice && root.wifiDevice.networks ? root.wifiDevice.networks.values.slice() : []
    nets = nets.filter(function(n) { return n && n.name })
    nets.sort(function(a, b) {
      if (a.connected !== b.connected) return a.connected ? -1 : 1
      return (b.signalStrength || 0) - (a.signalStrength || 0)
    })
    return nets
  }
  readonly property var connectedNetwork: {
    for (var i = 0; i < root.wifiNetworks.length; i++)
      if (root.wifiNetworks[i].connected) return root.wifiNetworks[i]
    return null
  }
  property string wifiSsid: ""
  property string connectingSsid: ""

  function setWifiScan(on) {
    if (root.wifiDevice) root.wifiDevice.scannerEnabled = on && root.opened
  }

  function networkNamed(ssid) {
    for (var i = 0; i < root.wifiNetworks.length; i++)
      if (root.wifiNetworks[i].name === ssid) return root.wifiNetworks[i]
    return null
  }

  function needsPassword(net) {
    return net && !net.known && net.security !== WifiSecurityType.Open && net.security !== WifiSecurityType.Owe
  }

  function chooseNetwork(net) {
    if (!net || net.connected) return
    root.message = ""
    if (needsPassword(net)) {
      root.wifiSsid = net.name
      wifiPassword.text = ""
      wifiPassword.forceActiveFocus()
    } else {
      root.connect(net, "")
    }
  }

  function connect(net, psk) {
    if (!net) return
    root.connectingSsid = net.name
    root.message = "Connecting to " + net.name + "…"
    connectTimeout.restart()
    if (psk) net.connectWithPsk(psk)
    else net.connect()
  }

  Timer {
    id: connectTimeout
    interval: 45000
    onTriggered: if (root.connectingSsid) {
      root.message = "Could not connect to " + root.connectingSsid + "."
      root.connectingSsid = ""
    }
  }

  Connections {
    target: root.connectingSsid ? root.networkNamed(root.connectingSsid) : null
    function onConnectionFailed(reason) {
      root.message = "Could not connect to " + root.connectingSsid + "."
      var net = root.networkNamed(root.connectingSsid)
      // A known network fails here too when its saved password is wrong: ask again.
      if (net && net.security !== WifiSecurityType.Open && net.security !== WifiSecurityType.Owe) {
        root.message += " Check the password."
        root.wifiSsid = root.connectingSsid
      }
      root.connectingSsid = ""
      connectTimeout.stop()
    }
    function onConnectedChanged() {
      var net = root.networkNamed(root.connectingSsid)
      if (net && net.connected) {
        root.message = "Connected to " + net.name + "."
        root.connectingSsid = ""
        root.wifiSsid = ""
        connectTimeout.stop()
        osk.hide()
      }
    }
  }

  // ---- time zone
  property var zones: []
  property string currentZone: ""
  readonly property var shownZones: {
    var f = zoneFilter.text.toLowerCase().replace(/ /g, "_")
    if (!f) return root.zones
    return root.zones.filter(function(z) { return z.toLowerCase().indexOf(f) >= 0 })
  }

  Process {
    id: zonesProcess
    command: ["sh", "-c", "timedatectl show -p Timezone --value; timedatectl list-timezones"]
    stdout: StdioCollector {
      onStreamFinished: {
        var lines = String(text).split("\n").filter(function(l) { return l.length > 0 })
        root.currentZone = lines.length ? lines[0] : ""
        root.zones = lines.slice(1)
      }
    }
  }

  function setZone(zone) {
    if (!zone || zone === root.currentZone) return
    root.busy = true
    root.message = "Setting the time zone…"
    zoneProcess.zone = zone
    zoneProcess.command = root.setupDone
      ? ["timedatectl", "set-timezone", zone]
      : ["sudo", "-n", "/usr/local/sbin/sunstone-setup-apply", "timezone", zone]
    zoneProcess.running = true
  }

  Process {
    id: zoneProcess
    property string zone: ""
    stderr: StdioCollector { id: zoneErr }
    onExited: function(exitCode) {
      root.busy = false
      if (exitCode === 0) {
        root.currentZone = zone
        root.message = "Time zone: " + zone.replace(/_/g, " ")
        osk.hide()
        Quickshell.execDetached(["omarchy-shell", "-q", "omarchy.clock", "refresh"])
      } else {
        root.message = "Could not set the time zone: " + (String(zoneErr.text).trim() || "exit " + exitCode)
      }
    }
  }

  // ---- finish
  function finish() {
    if (root.setupDone) { root.dismiss(); return }
    root.busy = true
    finishProcess.running = true
  }

  Process {
    id: finishProcess
    command: ["sudo", "-n", "/usr/local/sbin/sunstone-setup-apply", "finish"]
    stderr: StdioCollector { id: finishErr }
    onExited: function(exitCode) {
      root.busy = false
      if (exitCode === 0) {
        root.setupDone = true
        root.dismiss()
      } else {
        root.message = "Could not finish setup: " + (String(finishErr.text).trim() || "exit " + exitCode)
      }
    }
  }

  // ---- view
  readonly property var titles: ({
    welcome: root.setupDone ? "Tablet setup" : "Welcome to Omarchy",
    password: "Choose a password",
    wifi: "Connect to Wi-Fi",
    timezone: "Time zone",
    finished: "All set"
  })
  // The keyboard takes about two thirds of the screen: drop the explanations meanwhile.
  readonly property bool compact: osk.shown

  component Body: Text {
    width: parent ? parent.width : 0
    visible: !root.compact
    color: root.foreground
    opacity: 0.8
    font.family: root.fontFamily
    font.pixelSize: Style.font.title
    wrapMode: Text.WordWrap
  }

  component Field: TextField {
    width: parent ? parent.width : 0
    font.pixelSize: Style.font.heading
    verticalPadding: Style.space(root.compact ? 6 : 10)
    onActiveFocusChanged: if (activeFocus) osk.show()
    // A tap on a field that already has focus brings the keyboard back after it was put away.
    TapHandler {
      acceptedDevices: PointerDevice.TouchScreen
      onTapped: osk.show()
    }
  }

  component Choice: Rectangle {
    id: choice
    property string label: ""
    property string detail: ""
    property bool current: false
    signal picked()
    width: ListView.view ? ListView.view.width : 0
    height: root.rowHeight
    radius: Style.cornerRadius
    color: current ? Color.menu.selectedBackground : "transparent"
    Text {
      anchors.left: parent.left
      anchors.leftMargin: Style.space(10)
      anchors.right: detailText.left
      anchors.rightMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      text: choice.label
      color: choice.current ? Color.menu.selectedText : root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.heading
      elide: Text.ElideRight
    }
    Text {
      id: detailText
      anchors.right: parent.right
      anchors.rightMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      text: choice.detail
      color: choice.current ? Color.menu.selectedText : root.foreground
      opacity: 0.7
      font.family: root.fontFamily
      font.pixelSize: Style.font.title
    }
    MouseArea { anchors.fill: parent; onClicked: choice.picked() }
  }

  PanelWindow {
    id: panel
    visible: root.opened
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "omarchy-tablet-setup"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: osk.focusMode(WlrKeyboardFocus.Exclusive)
    exclusionMode: ExclusionMode.Ignore
    margins.bottom: osk.inset

    Rectangle {
      anchors.fill: parent
      color: root.background
    }

    BorderSurface {
      id: card
      width: Math.min(Style.space(760), panel.width - Style.space(root.compact ? 8 : 32))
      height: root.compact ? panel.height - Style.space(8) : Math.min(Style.space(620), panel.height - Style.space(32))
      anchors.centerIn: parent
      radius: Style.cornerRadius
      color: root.background
      borderSpec: root.borderSpec
      padding: Style.space(root.compact ? 10 : 24)

      Column {
        id: content
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        spacing: Style.space(root.compact ? 6 : 14)

        // Title on the left, the step's buttons on the right: they stay in reach above the keyboard.
        Item {
          width: parent.width
          height: Math.max(title.implicitHeight, buttons.height)

          Text {
            id: title
            anchors.left: parent.left
            anchors.right: buttons.left
            anchors.rightMargin: Style.space(12)
            anchors.verticalCenter: parent.verticalCenter
            text: root.titles[root.page] || ""
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: root.compact ? Style.font.heading : Style.font.display
            elide: Text.ElideRight
          }

          Row {
            id: buttons
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(10)

            Button {
              text: root.setupDone ? "Close" : "Set up later"
              visible: root.page === "welcome"
              bordered: true
              fontSize: Style.font.heading
              onClicked: root.dismiss()
            }
            Button {
              text: "Back"
              visible: root.page !== "welcome" && root.page !== "finished"
              bordered: true
              fontSize: Style.font.heading
              onClicked: root.go(-1)
            }
            Button {
              text: root.page === "welcome" ? "Start"
                : root.page === "password" ? "Set password"
                : root.page === "finished" ? "Done"
                : "Next"
              enabled: !root.busy
              selected: true
              bordered: true
              fontSize: Style.font.heading
              onClicked: {
                if (root.page === "password") root.submitPassword()
                else if (root.page === "finished") root.finish()
                else root.go(1)
              }
            }
          }
        }

        Text {
          width: parent.width
          visible: root.message !== ""
          text: root.message
          color: root.accent
          font.family: root.fontFamily
          font.pixelSize: Style.font.title
          wrapMode: Text.WordWrap
        }

        // The current step fills the rest.
        Item {
          id: stepArea
          width: parent.width
          height: content.height - y

          Column {
            anchors.fill: parent
            spacing: Style.space(14)
            visible: root.page === "welcome"
            Body {
              text: root.setupDone
                ? "Connect to Wi-Fi or change the time zone."
                : "Let's get your tablet ready: choose a password, connect to Wi-Fi and set the time zone. Tap a text box to bring up the keyboard."
            }
          }

          Column {
            anchors.fill: parent
            spacing: Style.space(root.compact ? 6 : 12)
            visible: root.page === "password"
            Body { text: "It replaces the default password (alarm) for you and for root. You need it to unlock the screen, for sudo and for SSH." }
            Field { id: passwordField; password: !showPassword.checked; placeholderText: "New password"; onAccepted: repeatField.forceActiveFocus() }
            Field { id: repeatField; password: !showPassword.checked; placeholderText: "Repeat it"; onAccepted: root.submitPassword() }
            Toggle { id: showPassword; width: parent.width; label: "Show password"; onClicked: checked = !checked }
          }

          Column {
            id: wifiPage
            anchors.fill: parent
            spacing: Style.space(root.compact ? 6 : 10)
            visible: root.page === "wifi"
            Body {
              text: !root.wifiDevice ? "No Wi-Fi adapter found."
                : root.connectedNetwork ? "Connected to " + root.connectedNetwork.name + ". Tap another network to switch."
                : "Tap a network."
            }
            Row {
              width: parent.width
              spacing: Style.space(10)
              visible: root.wifiSsid !== ""
              Field {
                id: wifiPassword
                width: parent.width - joinButton.width - parent.spacing
                password: true
                placeholderText: "Password for " + root.wifiSsid
                onAccepted: root.connect(root.networkNamed(root.wifiSsid), text)
              }
              Button {
                id: joinButton
                text: "Join"
                bordered: true
                fontSize: Style.font.heading
                onClicked: root.connect(root.networkNamed(root.wifiSsid), wifiPassword.text)
              }
            }
            ListView {
              width: parent.width
              height: wifiPage.height - y
              clip: true
              model: root.wifiNetworks
              boundsBehavior: Flickable.StopAtBounds
              delegate: Choice {
                required property var modelData
                label: modelData.name
                current: modelData.name === root.wifiSsid || modelData.connected
                detail: (modelData.connected ? "Connected  " : modelData.name === root.connectingSsid ? "Connecting…  " : "")
                  + (root.needsPassword(modelData) ? " " : "")
                  + Math.round((modelData.signalStrength || 0) * 100) + "%"
                onPicked: root.chooseNetwork(modelData)
              }
            }
          }

          Column {
            id: zonePage
            anchors.fill: parent
            spacing: Style.space(root.compact ? 6 : 10)
            visible: root.page === "timezone"
            Body { text: "Now: " + (root.currentZone || "unknown").replace(/_/g, " ") + ". Search for your city and tap it." }
            Field { id: zoneFilter; placeholderText: "Search, e.g. New York" }
            ListView {
              width: parent.width
              height: zonePage.height - y
              clip: true
              model: root.shownZones
              boundsBehavior: Flickable.StopAtBounds
              delegate: Choice {
                required property string modelData
                label: modelData.replace(/_/g, " ")
                current: modelData === root.currentZone
                onPicked: root.setZone(modelData)
              }
            }
          }

          Column {
            anchors.fill: parent
            spacing: Style.space(14)
            visible: root.page === "finished"
            Body {
              text: "Swipe up from the bottom edge for your apps, and in from the left or right edge to change workspace. "
                + "Setup > Tablet setup in the Omarchy menu brings this back for Wi-Fi and the time zone."
            }
          }
        }
      }
    }
  }
}
