import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Helpers.js" as Helpers

// Streamlined Mac-parity topbar Popover:
// - Header (hound icon + Diskhound + status dot + Settings shortcut)
// - Capacity ring + headroom summary card
// - Top watched directories leaderboard (compact)
// - Footer actions (Scan + Open Dashboard)
Panel {
  id: root
  moduleName: "diskhound"
  ipcTarget: "diskhound"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  property var client: null
  property var strings: null

  readonly property var barIdentity: hostWidget || root
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.45)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property string unitMode: client ? client.unitMode : "decimal"

  function t(key) {
    return strings ? strings.t(key) : key
  }

  function open() { root.controller.show() }
  function close() { root.controller.hide() }
  function toggle() {
    if (root.opened) root.close()
    else root.open()
  }

  function openDashboard(tab, section) {
    if (hostWidget && typeof hostWidget.openDashboard === "function") {
      hostWidget.openDashboard(tab || "home", section || "")
    }
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  function _handleKey(event) {
    var text = String(event.text || "")
    var shift = (event.modifiers & Qt.ShiftModifier) !== 0
    if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
      root.switchPanel(shift || event.key === Qt.Key_Backtab ? -1 : 1)
      event.accepted = true
      return
    }
    if (event.key === Qt.Key_Escape) {
      root.close()
      event.accepted = true
      return
    }
    if (text === "r" && client && client.cliAvailable) {
      client.triggerScan()
      event.accepted = true
      return
    }
    if (text === "1" || event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
      root.close()
      root.openDashboard("home")
      event.accepted = true
      return
    }
    if (text === "2") {
      root.close()
      root.openDashboard("cleanups")
      event.accepted = true
      return
    }
    if (text === "3") {
      root.close()
      root.openDashboard("settings")
      event.accepted = true
      return
    }
  }

  readonly property var gauge: Helpers.evaluateGauge(
    client ? client.snapshot : null,
    client ? client.warningGB : 10,
    client ? client.criticalGB : 5
  )
  readonly property string levelStr: client ? String(client.level || gauge.level || "ok") : "ok"
  readonly property color statusColor: Helpers.zoneColor(levelStr)

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(324))
    contentHeight: panel.fittedContentHeight(contentCol.implicitHeight, Style.space(480))

    Item {
      id: keyCatcher
      anchors.fill: parent
      focus: true
      Keys.priority: Keys.BeforeItem
      Keys.onPressed: function(event) { root._handleKey(event) }

      Column {
        id: contentCol
        width: parent.width
        spacing: Style.space(10)

        // --- Missing CLI state ---
        Column {
          visible: !client || !client.cliAvailable
          width: parent.width
          spacing: Style.space(8)

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: root.t("cli.missingTitle")
            color: root.urgent
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            font.bold: true
          }

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: root.t("cli.missingBody")
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.WordWrap
          }

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: root.t("cli.missingHint")
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }

          Button {
            width: parent.width
            text: root.t("action.recheck")
            bordered: true
            selected: true
            foreground: root.foreground
            accent: root.accent
            fontFamily: root.fontFamily
            onClicked: if (client) client.checkCli()
          }
        }

        // --- Compact Mac-parity Popover ---
        Column {
          visible: client !== null && client.cliAvailable
          width: parent.width
          spacing: Style.space(10)

          // 1. Header
          RowLayout {
            width: parent.width
            spacing: Style.space(7)

            DiskhoundIcon {
              iconSize: 20
              appLogo: true
              progress: root.gauge.progress
              level: root.levelStr
            }

            Text {
              textFormat: Text.PlainText
              text: "Diskhound"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
            }

            Rectangle {
              width: 7
              height: 7
              radius: 3.5
              color: root.statusColor
            }

            Item { Layout.fillWidth: true }

            Button {
              text: root.t("tab.settings")
              bordered: true
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              horizontalPadding: Style.space(8)
              verticalPadding: Style.space(3)
              onClicked: root.openDashboard("settings", "general")
            }
          }

          // 2. Capacity card
          Rectangle {
            width: parent.width
            implicitHeight: capRow.implicitHeight + Style.space(18)
            radius: Math.max(6, Style.cornerRadius)
            color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.05)
            border.width: 1
            border.color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.12)

            RowLayout {
              id: capRow
              anchors.fill: parent
              anchors.margins: Style.space(9)
              spacing: Style.space(12)

              CapacityRing {
                ringSize: 78
                progress: root.gauge.progress
                valueText: client && client.snapshot
                  ? Helpers.formatBytes(client.snapshot.hardAvailableBytes, root.unitMode)
                  : "—"
                subtitle: root.t("overview.freeSpace")
                level: root.levelStr
                foreground: root.foreground
                dim: root.dim
                fontFamily: root.fontFamily
              }

              Column {
                Layout.fillWidth: true
                spacing: Style.space(3)

                RowLayout {
                  spacing: Style.space(6)
                  Text {
                    textFormat: Text.PlainText
                    text: client && client.snapshot
                      ? root.t("overview.used").arg(Math.round(Helpers.usedPercentage(client.snapshot)))
                      : root.t("status.loading")
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body + 1
                    font.bold: true
                  }

                  Rectangle {
                    visible: client !== null && client.snapshot !== null
                    implicitWidth: popBadgeLbl.implicitWidth + 6
                    implicitHeight: popBadgeLbl.implicitHeight + 2
                    radius: 3
                    color: Qt.rgba(root.statusColor.r, root.statusColor.g, root.statusColor.b, 0.2)

                    Text {
                      id: popBadgeLbl
                      anchors.centerIn: parent
                      textFormat: Text.PlainText
                      text: root.t("status." + root.levelStr)
                      color: root.statusColor
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }
                }

                Text {
                  textFormat: Text.PlainText
                  text: {
                    if (!client || !client.snapshot) return root.t("overview.available")
                    var vol = root.t("overview.volume").arg(String(client.snapshot.volumePath || "/"))
                    var total = Helpers.formatBytes(client.snapshot.totalBytes, root.unitMode)
                    return vol + " · " + total
                  }
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                  width: parent.width
                }

                RowLayout {
                  spacing: Style.space(5)
                  Rectangle {
                    width: 6
                    height: 6
                    radius: 3
                    color: (client && client.daemonConnected) ? Helpers.ZONE_OK : root.dim
                  }
                  Text {
                    textFormat: Text.PlainText
                    text: (client && client.daemonConnected)
                      ? root.t("daemon.running")
                      : root.t("daemon.stopped")
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                  }
                }
              }
            }
          }

          // 3. Compact Watched Directories leaderboard
          DirectoriesCard {
            width: parent.width
            directories: client ? client.watchedDirectories : []
            warnMap: client ? client.dirWarnMap : ({})
            strings: root.strings
            foreground: root.foreground
            accent: root.accent
            urgent: root.urgent
            dim: root.dim
            fontFamily: root.fontFamily
            unitMode: root.unitMode
            maxItems: 4
            showManageLink: true
            onManageRequested: root.openDashboard("settings", "directories")
          }

          PanelSeparator {
            width: parent.width
            foreground: root.foreground
          }

          // 4. Footer actions (Scan + Cleanups + Home)
          RowLayout {
            width: parent.width
            spacing: Style.space(6)

            Button {
              text: (client && client.scanning) ? root.t("action.scanning") : root.t("action.scanNow")
              enabled: client !== null && !client.scanning
              bordered: true
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              horizontalPadding: Style.space(8)
              verticalPadding: Style.space(4)
              onClicked: if (client) client.triggerScan()
            }

            Item { Layout.fillWidth: true }

            Button {
              text: root.t("tab.cleanups")
              bordered: true
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              horizontalPadding: Style.space(8)
              verticalPadding: Style.space(4)
              onClicked: root.openDashboard("cleanups", "")
            }

            Button {
              text: root.t("tab.home") + " ↗"
              bordered: true
              selected: true
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              horizontalPadding: Style.space(10)
              verticalPadding: Style.space(4)
              onClicked: root.openDashboard("home", "")
            }
          }
        }
      }
    }
  }
}
