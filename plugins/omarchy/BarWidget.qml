import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Helpers.js" as Helpers

BarWidget {
  id: root
  moduleName: "diskhound"

  readonly property string pluginDir: {
    var here = Qt.resolvedUrl(".").toString()
    return here.replace(/^file:\/\//, "").replace(/\/$/, "")
  }

  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false
  readonly property bool popoutSwitchClosing: panelLoader.item ? panelLoader.item.popoutSwitchClosing === true : false
  readonly property bool dashboardOpen: dashboardLoader.item ? dashboardLoader.item.shown === true : false

  function open() {
    if (panelLoader.item) panelLoader.item.open()
  }

  function close() {
    if (panelLoader.item) panelLoader.item.close()
  }

  function togglePanel() {
    if (panelLoader.item) panelLoader.item.toggle()
  }

  function closeForPopoutSwitch() {
    if (panelLoader.item) panelLoader.item.closeForPopoutSwitch()
  }

  function openDashboard(tab, settingsSection) {
    root.close()
    if (dashboardLoader.item) {
      dashboardLoader.item.openTo(tab || "home", settingsSection || "")
    }
  }

  function closeDashboard() {
    if (dashboardLoader.item) dashboardLoader.item.close()
  }

  function toggleDashboard(tab) {
    if (root.dashboardOpen) root.closeDashboard()
    else root.openDashboard(tab || "home", "")
  }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
    if ("client" in target) target.client = diskhoundClient
    if ("strings" in target) target.strings = strings
  }

  function injectDashboard() {
    var target = dashboardLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("client" in target) target.client = diskhoundClient
    if ("strings" in target) target.strings = strings
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: {
    injectPanel()
    injectDashboard()
  }
  onSettingsChanged: injectPanel()

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  DiskhoundClient {
    id: diskhoundClient
    pluginDir: root.pluginDir
    customCliPath: String(root.setting("cliPath", ""))
    panelOpen: root.opened || root.dashboardOpen
  }

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  Loader {
    id: dashboardLoader
    active: true
    source: Qt.resolvedUrl("DashboardOverlay.qml")
    onLoaded: {
      root.injectDashboard()
      Qt.callLater(root.injectDashboard)
    }
  }

  IpcHandler {
    target: "diskhound"

    function open() { root.open() }
    function close() { root.close(); root.closeDashboard() }
    function show() { root.open() }
    function hide() { root.close(); root.closeDashboard() }
    function toggle() { root.togglePanel() }
    function scan() { diskhoundClient.triggerScan() }
    function dashboard() { root.toggleDashboard("home") }
    function cleanups() { root.openDashboard("cleanups", "") }
    function settings() { root.openDashboard("settings", "") }
  }

  readonly property var gaugeState: Helpers.evaluateGauge(
    diskhoundClient.snapshot,
    diskhoundClient.warningGB,
    diskhoundClient.criticalGB
  )
  readonly property real gaugeProgress: gaugeState.progress
  readonly property string activeLevel: diskhoundClient.cliAvailable ? String(diskhoundClient.level || gaugeState.level || "ok") : "ok"
  readonly property color zoneAccent: Helpers.zoneColor(activeLevel)
  readonly property bool showSpaceMetric: !button.vertical && diskhoundClient.showSpaceInBar

  readonly property string headroomLabel: {
    if (!diskhoundClient.cliAvailable) return "—"
    if (!diskhoundClient.snapshot) return "…"
    return Helpers.formatCompactGB(diskhoundClient.snapshot.hardAvailableBytes, diskhoundClient.unitMode)
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    labelVisible: false
    hasVisualContent: true
    dimmed: !diskhoundClient.cliAvailable

    implicitWidth: vertical
      ? barSize
      : Math.max(Style.bar.iconSlot, pillRow.implicitWidth + scaledHorizontalMargin * 2)
    implicitHeight: vertical
      ? Style.bar.iconSlot
      : barSize

    Row {
      id: pillRow
      anchors.centerIn: parent
      spacing: Style.space(5)
      scale: button.pressScale

      DiskhoundIcon {
        anchors.verticalCenter: parent.verticalCenter
        iconSize: Math.max(Style.bar.iconSize, 17)
        color: button.foreground
        progress: root.gaugeProgress
        level: root.activeLevel
      }

      // Mac-parity stacked readout: compact free space on top + 3px rounded colored bar below
      Column {
        visible: root.showSpaceMetric
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2

        Text {
          id: metricLabel
          anchors.horizontalCenter: parent.horizontalCenter
          textFormat: Text.PlainText
          text: root.headroomLabel
          color: button.foreground
          font.family: button.fontFamily
          font.pixelSize: Math.max(9, Style.font.caption)
          font.weight: Font.DemiBold
          renderType: Text.NativeRendering
        }

        Rectangle {
          id: barTrack
          width: Math.max(32, metricLabel.implicitWidth + 2)
          height: 3
          radius: 1.5
          color: Qt.rgba(button.foreground.r, button.foreground.g, button.foreground.b, 0.22)

          Rectangle {
            width: root.gaugeProgress > 0
              ? Math.min(parent.width, Math.max(parent.height, parent.width * root.gaugeProgress))
              : 0
            height: parent.height
            radius: parent.radius
            color: root.zoneAccent
          }
        }
      }
    }

    tooltipText: {
      if (!diskhoundClient.cliAvailable) {
        return Helpers.neutralizeMarkup(strings.t("tooltip.missing"))
      }
      var levelKey = "status." + root.activeLevel
      var lines = [
        Helpers.neutralizeMarkup(strings.t("tooltip.header").arg(strings.t(levelKey)))
      ]
      if (diskhoundClient.snapshot) {
        var avail = Helpers.formatBytes(diskhoundClient.snapshot.hardAvailableBytes, diskhoundClient.unitMode)
        var pct = Helpers.usedPercentage(diskhoundClient.snapshot).toFixed(1)
        lines.push(Helpers.neutralizeMarkup(strings.t("tooltip.available").arg(avail).arg(pct)))
      }
      lines.push(Helpers.neutralizeMarkup(
        diskhoundClient.daemonConnected ? strings.t("tooltip.daemonOn") : strings.t("tooltip.daemonOff")
      ))
      lines.push(Helpers.neutralizeMarkup(strings.t("tooltip.clickHint")))
      return lines.join("\n")
    }

    onPressed: function(b) {
      if (b === Qt.MiddleButton) {
        diskhoundClient.triggerScan()
      } else if (b === Qt.RightButton) {
        root.toggleDashboard("home")
      } else {
        root.togglePanel()
      }
    }
  }
}
