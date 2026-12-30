import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons
import qs.Ui
import "Helpers.js" as Helpers

// Settings sections: General (bar display, capacity units, CLI info) & Monitoring (thresholds, intervals, daemon).
Flickable {
  id: root

  property string section: "general"
  property var client: null
  property var strings: null
  property color foreground: Color.foreground
  property color accent: Color.accent
  property color urgent: Color.urgent
  property color dim: Qt.darker(foreground, 1.45)
  property color borderColor: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.16)
  property string fontFamily: Style.font.family

  contentWidth: width
  contentHeight: col.implicitHeight
  clip: true
  boundsBehavior: Flickable.StopAtBounds
  ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

  property string savedNotice: ""

  function t(key) {
    return strings ? strings.t(key) : key
  }

  function syncFields() {
    if (!client || !client.config) return
    warnField.text = String(client.config.warningGB !== undefined ? client.config.warningGB : 10)
    critField.text = String(client.config.criticalGB !== undefined ? client.config.criticalGB : 5)
    sampleField.text = String(client.config.sampleIntervalSeconds !== undefined ? client.config.sampleIntervalSeconds : 60)
    dirScanField.text = String(client.config.directoryScanIntervalSeconds !== undefined ? client.config.directoryScanIntervalSeconds : 600)
    retentionField.text = String(client.config.retentionDays !== undefined ? client.config.retentionDays : 90)
  }

  Component.onCompleted: syncFields()
  Connections {
    target: root.client
    function onConfigChanged() { root.syncFields() }
  }

  function saveMonitoring() {
    if (!client || !client.config) return
    var next = JSON.parse(JSON.stringify(client.config))
    var w = parseFloat(warnField.text)
    var c = parseFloat(critField.text)
    var si = parseInt(sampleField.text, 10)
    var di = parseInt(dirScanField.text, 10)
    var rd = parseInt(retentionField.text, 10)
    if (isFinite(w) && w > 0) next.warningGB = w
    if (isFinite(c) && c > 0) next.criticalGB = c
    if (isFinite(si) && si >= 5) next.sampleIntervalSeconds = si
    if (isFinite(di) && di >= 30) next.directoryScanIntervalSeconds = di
    if (isFinite(rd) && rd >= 1) next.retentionDays = rd
    root.savedNotice = ""
    client.saveConfig(next, function(err) {
      root.savedNotice = err ? err.message : root.t("settings.saved")
    })
  }

  Column {
    id: col
    width: root.width
    spacing: 12

    Text {
      textFormat: Text.PlainText
      text: root.section === "general" ? root.t("settings.general") : root.t("settings.monitoring")
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      font.bold: true
    }

    // --- GENERAL SECTION ---
    Rectangle {
      visible: root.section === "general"
      width: parent.width
      implicitHeight: genCol.implicitHeight + 20
      radius: Math.max(6, Style.cornerRadius)
      color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
      border.width: 1
      border.color: root.borderColor

      Column {
        id: genCol
        anchors.fill: parent
        anchors.margins: 10
        spacing: 10

        RowLayout {
          width: parent.width
          Text {
            text: root.t("settings.showSpaceInBar")
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            Layout.fillWidth: true
          }
          Button {
            text: (client && client.showSpaceInBar) ? root.t("common.on") : root.t("common.off")
            bordered: true
            selected: client !== null && client.showSpaceInBar
            foreground: root.foreground
            accent: root.accent
            fontFamily: root.fontFamily
            fontSize: Style.font.caption
            horizontalPadding: 10
            verticalPadding: 3
            onClicked: if (client) client.saveUiPrefs(!client.showSpaceInBar, client.unitMode)
          }
        }

        Rectangle { width: parent.width; height: 1; color: root.borderColor }

        RowLayout {
          width: parent.width
          spacing: 6
          Text {
            text: root.t("settings.capacityUnits")
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            Layout.fillWidth: true
          }
          Button {
            text: "GB (1000)"
            bordered: true
            selected: !client || client.unitMode === "decimal"
            foreground: root.foreground
            accent: root.accent
            fontFamily: root.fontFamily
            fontSize: Style.font.caption
            horizontalPadding: 8
            verticalPadding: 3
            onClicked: if (client) client.saveUiPrefs(client.showSpaceInBar, "decimal")
          }
          Button {
            text: "GiB (1024)"
            bordered: true
            selected: client !== null && client.unitMode === "binary"
            foreground: root.foreground
            accent: root.accent
            fontFamily: root.fontFamily
            fontSize: Style.font.caption
            horizontalPadding: 8
            verticalPadding: 3
            onClicked: if (client) client.saveUiPrefs(client.showSpaceInBar, "binary")
          }
        }

        Rectangle { width: parent.width; height: 1; color: root.borderColor }

        RowLayout {
          width: parent.width
          spacing: 8
          Text {
            text: root.t("settings.cliPath")
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
          Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: (client && client.cliPath) ? client.cliPath : "—"
            color: root.foreground
            font.family: "monospace"
            font.pixelSize: Style.font.caption
            elide: Text.ElideMiddle
            horizontalAlignment: Text.AlignRight
          }
        }
      }
    }

    // --- MONITORING SECTION ---
    Rectangle {
      visible: root.section === "monitoring"
      width: parent.width
      implicitHeight: monCol.implicitHeight + 20
      radius: Math.max(6, Style.cornerRadius)
      color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
      border.width: 1
      border.color: root.borderColor

      Column {
        id: monCol
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8

        RowLayout {
          width: parent.width
          Text { text: root.t("settings.warningGB"); color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; Layout.fillWidth: true }
          TextField {
            id: warnField; implicitWidth: 80; horizontalAlignment: Text.AlignRight
            color: root.foreground; font.family: "monospace"; font.pixelSize: Style.font.caption
            background: Rectangle { radius: 4; color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06); border.width: 1; border.color: root.borderColor }
          }
        }

        RowLayout {
          width: parent.width
          Text { text: root.t("settings.criticalGB"); color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; Layout.fillWidth: true }
          TextField {
            id: critField; implicitWidth: 80; horizontalAlignment: Text.AlignRight
            color: root.foreground; font.family: "monospace"; font.pixelSize: Style.font.caption
            background: Rectangle { radius: 4; color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06); border.width: 1; border.color: root.borderColor }
          }
        }

        RowLayout {
          width: parent.width
          Text { text: root.t("settings.sampleInterval"); color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; Layout.fillWidth: true }
          TextField {
            id: sampleField; implicitWidth: 80; horizontalAlignment: Text.AlignRight
            color: root.foreground; font.family: "monospace"; font.pixelSize: Style.font.caption
            background: Rectangle { radius: 4; color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06); border.width: 1; border.color: root.borderColor }
          }
        }

        RowLayout {
          width: parent.width
          Text { text: root.t("settings.dirScanInterval"); color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; Layout.fillWidth: true }
          TextField {
            id: dirScanField; implicitWidth: 80; horizontalAlignment: Text.AlignRight
            color: root.foreground; font.family: "monospace"; font.pixelSize: Style.font.caption
            background: Rectangle { radius: 4; color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06); border.width: 1; border.color: root.borderColor }
          }
        }

        RowLayout {
          width: parent.width
          Text { text: root.t("settings.retentionDays"); color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; Layout.fillWidth: true }
          TextField {
            id: retentionField; implicitWidth: 80; horizontalAlignment: Text.AlignRight
            color: root.foreground; font.family: "monospace"; font.pixelSize: Style.font.caption
            background: Rectangle { radius: 4; color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06); border.width: 1; border.color: root.borderColor }
          }
        }

        RowLayout {
          width: parent.width
          spacing: 8
          Text {
            visible: root.savedNotice.length > 0
            text: root.savedNotice
            color: Helpers.ZONE_OK
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            Layout.fillWidth: true
          }
          Item { visible: root.savedNotice.length === 0; Layout.fillWidth: true }
          Button {
            text: root.t("action.save")
            enabled: client !== null && !client.savingConfig
            bordered: true
            selected: true
            foreground: root.foreground
            accent: root.accent
            fontFamily: root.fontFamily
            fontSize: Style.font.caption
            horizontalPadding: 10
            verticalPadding: 3
            onClicked: root.saveMonitoring()
          }
        }
      }
    }

    // Daemon control strip under Monitoring
    Rectangle {
      visible: root.section === "monitoring"
      width: parent.width
      implicitHeight: daemonRow.implicitHeight + 18
      radius: Math.max(6, Style.cornerRadius)
      color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
      border.width: 1
      border.color: root.borderColor

      RowLayout {
        id: daemonRow
        anchors.fill: parent
        anchors.margins: 9
        spacing: 8

        Rectangle {
          width: 8
          height: 8
          radius: 4
          color: (client && client.daemonConnected) ? Helpers.ZONE_OK : root.dim
        }

        Text {
          Layout.fillWidth: true
          textFormat: Text.PlainText
          text: (client && client.daemonConnected) ? root.t("daemon.running") : root.t("daemon.stopped")
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }

        Button {
          text: root.t("action.restartDaemon")
          bordered: true
          foreground: root.foreground
          accent: root.accent
          fontFamily: root.fontFamily
          fontSize: Style.font.caption
          horizontalPadding: 8
          verticalPadding: 3
          onClicked: if (client) client.restartDaemon()
        }
      }
    }
  }
}
