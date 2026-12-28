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

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: injectPanel()
  onSettingsChanged: injectPanel()

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  DiskhoundClient {
    id: diskhoundClient
    pluginDir: root.pluginDir
    customCliPath: String(root.setting("cliPath", ""))
    panelOpen: root.opened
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

  IpcHandler {
    target: "diskhound"

    function open() { root.open() }
    function close() { root.close() }
    function show() { root.open() }
    function hide() { root.close() }
    function toggle() { root.togglePanel() }
    function scan() { diskhoundClient.triggerScan() }
  }

  readonly property color statusTint: {
    if (!diskhoundClient.cliAvailable) return button.foreground
    return Helpers.levelColor(
      diskhoundClient.level,
      button.foreground,
      Commons.Color.accent,
      Commons.Color.urgent
    )
  }

  readonly property string headroomLabel: {
    if (!diskhoundClient.cliAvailable) return "—"
    if (!diskhoundClient.snapshot) return "…"
    return Helpers.formatCompactGB(diskhoundClient.snapshot.hardAvailableBytes)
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
        iconSize: Style.bar.iconSize
        color: root.statusTint
        level: diskhoundClient.level
      }

      Text {
        visible: !button.vertical
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: root.headroomLabel
        color: root.statusTint
        font.family: button.fontFamily
        font.pixelSize: Style.font.bodySmall
        font.weight: diskhoundClient.level === "ok" ? Font.Normal : Font.DemiBold
        renderType: Text.NativeRendering
      }
    }

    tooltipText: {
      if (!diskhoundClient.cliAvailable) {
        return Helpers.neutralizeMarkup(strings.t("tooltip.missing"))
      }
      var levelKey = "status." + diskhoundClient.level
      var lines = [
        Helpers.neutralizeMarkup(strings.t("tooltip.header").arg(strings.t(levelKey)))
      ]
      if (diskhoundClient.snapshot) {
        var avail = Helpers.formatBytes(diskhoundClient.snapshot.hardAvailableBytes)
        var pct = Helpers.usedPercentage(diskhoundClient.snapshot).toFixed(1)
        lines.push(Helpers.neutralizeMarkup(strings.t("tooltip.available").arg(avail).arg(pct)))
      }
      lines.push(Helpers.neutralizeMarkup(
        diskhoundClient.daemonConnected ? strings.t("tooltip.daemonOn") : strings.t("tooltip.daemonOff")
      ))
      return lines.join("\n")
    }

    onPressed: function(b) {
      if (b === Qt.MiddleButton) {
        diskhoundClient.triggerScan()
      } else {
        root.togglePanel()
      }
    }
  }
}
