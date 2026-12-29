import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Helpers.js" as Helpers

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

  function t(key) {
    return strings ? strings.t(key) : key
  }

  function open() {
    root.controller.show()
  }

  function close() {
    root.controller.hide()
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open()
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
    }
  }

  readonly property string levelStr: client ? String(client.level || "ok") : "ok"
  readonly property color statusBadgeColor: Helpers.badgeColor(levelStr, accent, urgent)

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(376))
    contentHeight: panel.fittedContentHeight(contentCol.implicitHeight, Style.space(620))

    Item {
      id: keyCatcher
      anchors.fill: parent
      focus: true
      Keys.priority: Keys.BeforeItem
      Keys.onPressed: function(event) { root._handleKey(event) }

      Flickable {
        id: flickable
        anchors.fill: parent
        contentWidth: width
        contentHeight: contentCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: contentCol
          width: flickable.width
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

          // --- Main dashboard when CLI is available ---
          Column {
            visible: client !== null && client.cliAvailable
            width: parent.width
            spacing: Style.space(10)

            // 1. Overview header
            RowLayout {
              width: parent.width
              spacing: Style.space(6)

              Column {
                Layout.fillWidth: true
                spacing: Style.space(2)

                RowLayout {
                  spacing: Style.space(6)

                  Text {
                    textFormat: Text.PlainText
                    text: client && client.snapshot
                      ? Helpers.formatBytes(client.snapshot.hardAvailableBytes)
                      : root.t("status.loading")
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body + 4
                    font.bold: true
                  }

                  Rectangle {
                    implicitWidth: badgeText.implicitWidth + Style.space(10)
                    implicitHeight: badgeText.implicitHeight + Style.space(4)
                    radius: Math.min(3, Style.cornerRadius)
                    color: Qt.rgba(root.statusBadgeColor.r, root.statusBadgeColor.g, root.statusBadgeColor.b, 0.2)

                    Text {
                      id: badgeText
                      anchors.centerIn: parent
                      textFormat: Text.PlainText
                      text: root.t("status." + root.levelStr)
                      color: root.statusBadgeColor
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
                    var used = root.t("overview.used").arg(Helpers.usedPercentage(client.snapshot).toFixed(1))
                    return vol + " · " + used
                  }
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
              }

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
            }

            // Secondary metrics strip (VM Swap + Daemon indicator)
            RowLayout {
              width: parent.width
              spacing: Style.space(8)

              RowLayout {
                spacing: Style.space(5)

                Rectangle {
                  width: Style.space(6)
                  height: Style.space(6)
                  radius: width / 2
                  color: (client && client.daemonConnected) ? root.accent : root.dim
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

              Item { Layout.fillWidth: true }

              Text {
                visible: client !== null && client.snapshot !== null && Number(client.snapshot.vmSwapTotalBytes || 0) > 0
                textFormat: Text.PlainText
                text: (client && client.snapshot)
                  ? root.t("overview.swap")
                      .arg(Helpers.formatBytes(client.snapshot.vmSwapUsedBytes))
                      .arg(Helpers.formatBytes(client.snapshot.vmSwapTotalBytes))
                  : ""
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }

            Text {
              visible: client !== null && client.lastError.length > 0
              width: parent.width
              textFormat: Text.PlainText
              text: client ? client.lastError : ""
              color: root.urgent
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            PanelSeparator {
              width: parent.width
              foreground: root.foreground
            }

            // 2. 24h Headroom Trend Chart
            HeadroomChart {
              width: parent.width
              samples: client ? client.historySamples : []
              strings: root.strings
              foreground: root.foreground
              accent: root.accent
              urgent: root.urgent
              dim: root.dim
              fontFamily: root.fontFamily
              level: root.levelStr
            }

            PanelSeparator {
              width: parent.width
              foreground: root.foreground
            }

            // 3. Watched Directories Leaderboard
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
            }

            PanelSeparator {
              width: parent.width
              foreground: root.foreground
            }

            // 4. One-Click Cleanup Recipes
            CleanupsCard {
              width: parent.width
              recipes: client ? client.cleanupRecipes : []
              runningRecipeId: client ? client.runningRecipeId : ""
              feedbackMap: client ? client.recipeFeedback : ({})
              strings: root.strings
              foreground: root.foreground
              accent: root.accent
              urgent: root.urgent
              dim: root.dim
              fontFamily: root.fontFamily
              onRunRequested: function(id) {
                if (client) client.runCleanup(id)
              }
            }
          }
        }
      }
    }
  }
}
