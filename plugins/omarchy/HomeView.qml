import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons
import "Helpers.js" as Helpers

// Dashboard Home tab: capacity overview card + 24h headroom trend + watched directories leaderboard.
Flickable {
  id: root

  property var client: null
  property var strings: null
  property color foreground: Color.foreground
  property color accent: Color.accent
  property color urgent: Color.urgent
  property color dim: Qt.darker(foreground, 1.45)
  property color borderColor: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.16)
  property string fontFamily: Style.font.family
  property string unitMode: "decimal"

  signal openFoldersSettings()

  contentWidth: width
  contentHeight: col.implicitHeight
  clip: true
  boundsBehavior: Flickable.StopAtBounds
  ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

  function t(key) {
    return strings ? strings.t(key) : key
  }

  function scrollBy(delta) {
    var maxY = Math.max(0, contentHeight - height)
    contentY = Math.max(0, Math.min(maxY, contentY + delta))
  }

  readonly property var gauge: Helpers.evaluateGauge(
    client ? client.snapshot : null,
    client ? client.warningGB : 10,
    client ? client.criticalGB : 5
  )
  readonly property string levelStr: client ? String(client.level || gauge.level || "ok") : "ok"
  readonly property color statusColor: Helpers.zoneColor(levelStr)

  Column {
    id: col
    width: root.width
    spacing: 12

    // Top row: Capacity Summary (left) + 24h Trend Chart (right)
    RowLayout {
      width: parent.width
      spacing: 12

      // Left: Capacity card
      Rectangle {
        Layout.preferredWidth: Math.floor((parent.width - 12) * 0.48)
        Layout.fillHeight: true
        implicitHeight: Math.max(150, capCol.implicitHeight + 22)
        radius: Math.max(6, Style.cornerRadius)
        color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
        border.width: 1
        border.color: root.borderColor

        Column {
          id: capCol
          anchors.fill: parent
          anchors.margins: 11
          spacing: 10

          RowLayout {
            width: parent.width
            spacing: 12

            CapacityRing {
              ringSize: 92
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
              spacing: 4

              RowLayout {
                spacing: 6
                Text {
                  textFormat: Text.PlainText
                  text: client && client.snapshot
                    ? root.t("overview.used").arg(Math.round(Helpers.usedPercentage(client.snapshot)))
                    : root.t("status.loading")
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body + 2
                  font.bold: true
                }

                Rectangle {
                  implicitWidth: badgeLbl.implicitWidth + 8
                  implicitHeight: badgeLbl.implicitHeight + 3
                  radius: 3
                  color: Qt.rgba(root.statusColor.r, root.statusColor.g, root.statusColor.b, 0.2)

                  Text {
                    id: badgeLbl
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
                  var tot = Helpers.formatBytes(client.snapshot.totalBytes, root.unitMode)
                  return vol + " · " + tot
                }
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
                width: parent.width
              }

              Text {
                visible: client !== null && client.snapshot !== null && Number(client.snapshot.vmSwapTotalBytes || 0) > 0
                textFormat: Text.PlainText
                text: (client && client.snapshot)
                  ? root.t("overview.swap")
                      .arg(Helpers.formatBytes(client.snapshot.vmSwapUsedBytes, root.unitMode))
                      .arg(Helpers.formatBytes(client.snapshot.vmSwapTotalBytes, root.unitMode))
                  : ""
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }
          }

          RowLayout {
            width: parent.width
            spacing: 8

            RowLayout {
              spacing: 5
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

            Item { Layout.fillWidth: true }

            Text {
              textFormat: Text.PlainText
              text: root.t("overview.thresholds")
                .arg(client ? Number(client.warningGB).toFixed(0) : "10")
                .arg(client ? Number(client.criticalGB).toFixed(0) : "5")
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }
        }
      }

      // Right: 24h Trend Chart card
      Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        implicitHeight: Math.max(150, chartBox.implicitHeight + 22)
        radius: Math.max(6, Style.cornerRadius)
        color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
        border.width: 1
        border.color: root.borderColor

        HeadroomChart {
          id: chartBox
          anchors.fill: parent
          anchors.margins: 11
          samples: client ? client.historySamples : []
          strings: root.strings
          foreground: root.foreground
          accent: root.accent
          urgent: root.urgent
          dim: root.dim
          fontFamily: root.fontFamily
          level: root.levelStr
          unitMode: root.unitMode
        }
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

    // Bottom: Watched Directories leaderboard card
    Rectangle {
      width: parent.width
      implicitHeight: dirBox.implicitHeight + 22
      radius: Math.max(6, Style.cornerRadius)
      color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
      border.width: 1
      border.color: root.borderColor

      DirectoriesCard {
        id: dirBox
        anchors.fill: parent
        anchors.margins: 11
        directories: client ? client.watchedDirectories : []
        warnMap: client ? client.dirWarnMap : ({})
        strings: root.strings
        foreground: root.foreground
        accent: root.accent
        urgent: root.urgent
        dim: root.dim
        fontFamily: root.fontFamily
        unitMode: root.unitMode
        maxItems: 8
        showManageLink: true
        onManageRequested: root.openFoldersSettings()
      }
    }
  }
}
