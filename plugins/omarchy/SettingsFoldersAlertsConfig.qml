import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons
import qs.Ui
import "Helpers.js" as Helpers

// Settings sections: Folders (watched directories), Alerts (notifications & spikes), Config (file paths).
Flickable {
  id: root

  property string section: "directories"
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

  property string alertNotice: ""

  function t(key) {
    return strings ? strings.t(key) : key
  }

  readonly property var watchedDirs: (client && client.config && Array.isArray(client.config.watchedDirectories))
    ? client.config.watchedDirectories
    : []

  function syncAlertFields() {
    if (!client || !client.config) return
    spikeDropField.text = String(client.config.spikeDropGB !== undefined ? client.config.spikeDropGB : 1.0)
    spikeWindowField.text = String(client.config.spikeWindowMinutes !== undefined ? client.config.spikeWindowMinutes : 10)
    spikeCooldownField.text = String(client.config.spikeCooldownMinutes !== undefined ? client.config.spikeCooldownMinutes : 30)
    webhookField.text = String(client.config.alertWebhookURL || "")
    alertCmdField.text = String(client.config.alertCommand || "")
  }

  Component.onCompleted: syncAlertFields()
  Connections {
    target: root.client
    function onConfigChanged() { root.syncAlertFields() }
  }

  function addDirectory() {
    if (!client || !client.config) return
    var path = newDirPath.text.trim()
    if (!path) return
    var label = newDirLabel.text.trim() || path.split("/").pop() || path
    var warnMB = parseInt(newDirWarn.text, 10)
    var next = JSON.parse(JSON.stringify(client.config))
    if (!Array.isArray(next.watchedDirectories)) next.watchedDirectories = []
    var entry = { label: label, path: path, kind: "folder" }
    if (isFinite(warnMB) && warnMB > 0) entry.warnMB = warnMB
    next.watchedDirectories.push(entry)
    newDirLabel.text = ""
    newDirPath.text = ""
    newDirWarn.text = ""
    client.saveConfig(next)
  }

  function removeDirectory(index) {
    if (!client || !client.config) return
    var next = JSON.parse(JSON.stringify(client.config))
    if (!Array.isArray(next.watchedDirectories)) return
    next.watchedDirectories.splice(index, 1)
    client.saveConfig(next)
  }

  function toggleNotifications() {
    if (!client || !client.config) return
    var next = JSON.parse(JSON.stringify(client.config))
    next.localNotificationsEnabled = !Boolean(next.localNotificationsEnabled)
    client.saveConfig(next)
  }

  function saveAlerts() {
    if (!client || !client.config) return
    var next = JSON.parse(JSON.stringify(client.config))
    var sd = parseFloat(spikeDropField.text)
    var sw = parseInt(spikeWindowField.text, 10)
    var sc = parseInt(spikeCooldownField.text, 10)
    if (isFinite(sd) && sd > 0) next.spikeDropGB = sd
    if (isFinite(sw) && sw >= 1) next.spikeWindowMinutes = sw
    if (isFinite(sc) && sc >= 1) next.spikeCooldownMinutes = sc
    next.alertWebhookURL = webhookField.text.trim()
    next.alertCommand = alertCmdField.text.trim()
    root.alertNotice = ""
    client.saveConfig(next, function(err) {
      root.alertNotice = err ? err.message : root.t("settings.saved")
    })
  }

  Column {
    id: col
    width: root.width
    spacing: 10

    Text {
      textFormat: Text.PlainText
      text: root.section === "directories"
        ? root.t("settings.directories")
        : (root.section === "alerts" ? root.t("settings.alerts") : root.t("settings.config"))
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      font.bold: true
    }

    // --- FOLDERS SECTION ---
    Column {
      visible: root.section === "directories"
      width: parent.width
      spacing: 8

      Rectangle {
        width: parent.width
        implicitHeight: dirListCol.implicitHeight + 16
        radius: Math.max(6, Style.cornerRadius)
        color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
        border.width: 1
        border.color: root.borderColor

        Column {
          id: dirListCol
          anchors.fill: parent
          anchors.margins: 8
          spacing: 6

          Text {
            visible: root.watchedDirs.length === 0
            text: root.t("dirs.empty")
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }

          Repeater {
            model: root.watchedDirs

            RowLayout {
              required property var modelData
              required property int index
              width: parent.width
              spacing: 6

              Column {
                Layout.fillWidth: true
                spacing: 1
                Text {
                  width: parent.width
                  textFormat: Text.PlainText
                  text: String(modelData.label || modelData.path || "")
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  elide: Text.ElideRight
                }
                Text {
                  width: parent.width
                  textFormat: Text.PlainText
                  text: String(modelData.path || "") + (modelData.warnMB ? (" · warn " + modelData.warnMB + " MB") : "")
                  color: root.dim
                  font.family: "monospace"
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideMiddle
                }
              }

              Button {
                text: "✕"
                bordered: true
                foreground: root.urgent
                accent: root.urgent
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                horizontalPadding: 6
                verticalPadding: 2
                onClicked: root.removeDirectory(index)
              }
            }
          }
        }
      }

      // Add new watched folder
      Rectangle {
        width: parent.width
        implicitHeight: addDirCol.implicitHeight + 16
        radius: Math.max(6, Style.cornerRadius)
        color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
        border.width: 1
        border.color: root.borderColor

        Column {
          id: addDirCol
          anchors.fill: parent
          anchors.margins: 8
          spacing: 6

          Text {
            text: root.t("settings.addFolder")
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          RowLayout {
            width: parent.width
            spacing: 6
            TextField {
              id: newDirLabel
              placeholderText: root.t("settings.folderLabel")
              Layout.preferredWidth: 110
              color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.caption
              background: Rectangle { radius: 4; color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06); border.width: 1; border.color: root.borderColor }
            }
            TextField {
              id: newDirPath
              placeholderText: "~/Downloads"
              Layout.fillWidth: true
              color: root.foreground; font.family: "monospace"; font.pixelSize: Style.font.caption
              background: Rectangle { radius: 4; color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06); border.width: 1; border.color: root.borderColor }
            }
            TextField {
              id: newDirWarn
              placeholderText: "MB"
              Layout.preferredWidth: 62
              color: root.foreground; font.family: "monospace"; font.pixelSize: Style.font.caption
              background: Rectangle { radius: 4; color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06); border.width: 1; border.color: root.borderColor }
            }
            Button {
              text: "+"
              bordered: true
              selected: true
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              horizontalPadding: 9
              verticalPadding: 3
              onClicked: root.addDirectory()
            }
          }
        }
      }
    }

    // --- ALERTS SECTION ---
    Rectangle {
      visible: root.section === "alerts"
      width: parent.width
      implicitHeight: alertCol.implicitHeight + 20
      radius: Math.max(6, Style.cornerRadius)
      color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
      border.width: 1
      border.color: root.borderColor

      Column {
        id: alertCol
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8

        RowLayout {
          width: parent.width
          Text { text: root.t("settings.notifications"); color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; Layout.fillWidth: true }
          Button {
            text: (client && client.config && client.config.localNotificationsEnabled) ? root.t("common.on") : root.t("common.off")
            bordered: true
            selected: client !== null && client.config !== null && Boolean(client.config.localNotificationsEnabled)
            foreground: root.foreground; accent: root.accent; fontFamily: root.fontFamily; fontSize: Style.font.caption
            horizontalPadding: 10; verticalPadding: 3
            onClicked: root.toggleNotifications()
          }
        }

        RowLayout {
          width: parent.width
          Text { text: root.t("settings.spikeDropGB"); color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; Layout.fillWidth: true }
          TextField {
            id: spikeDropField; implicitWidth: 80; horizontalAlignment: Text.AlignRight
            color: root.foreground; font.family: "monospace"; font.pixelSize: Style.font.caption
            background: Rectangle { radius: 4; color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06); border.width: 1; border.color: root.borderColor }
          }
        }

        RowLayout {
          width: parent.width
          Text { text: root.t("settings.spikeWindow"); color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; Layout.fillWidth: true }
          TextField {
            id: spikeWindowField; implicitWidth: 80; horizontalAlignment: Text.AlignRight
            color: root.foreground; font.family: "monospace"; font.pixelSize: Style.font.caption
            background: Rectangle { radius: 4; color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06); border.width: 1; border.color: root.borderColor }
          }
        }

        RowLayout {
          width: parent.width
          Text { text: root.t("settings.spikeCooldown"); color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; Layout.fillWidth: true }
          TextField {
            id: spikeCooldownField; implicitWidth: 80; horizontalAlignment: Text.AlignRight
            color: root.foreground; font.family: "monospace"; font.pixelSize: Style.font.caption
            background: Rectangle { radius: 4; color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06); border.width: 1; border.color: root.borderColor }
          }
        }

        Text { text: root.t("settings.webhookURL"); color: root.dim; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
        TextField {
          id: webhookField; width: parent.width; placeholderText: "https://..."
          color: root.foreground; font.family: "monospace"; font.pixelSize: Style.font.caption
          background: Rectangle { radius: 4; color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06); border.width: 1; border.color: root.borderColor }
        }

        Text { text: root.t("settings.alertCommand"); color: root.dim; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
        TextField {
          id: alertCmdField; width: parent.width; placeholderText: "notify-send ..."
          color: root.foreground; font.family: "monospace"; font.pixelSize: Style.font.caption
          background: Rectangle { radius: 4; color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06); border.width: 1; border.color: root.borderColor }
        }

        RowLayout {
          width: parent.width
          Text { visible: root.alertNotice.length > 0; text: root.alertNotice; color: Helpers.ZONE_OK; font.family: root.fontFamily; font.pixelSize: Style.font.caption; Layout.fillWidth: true }
          Item { visible: root.alertNotice.length === 0; Layout.fillWidth: true }
          Button {
            text: root.t("action.save")
            bordered: true; selected: true
            foreground: root.foreground; accent: root.accent; fontFamily: root.fontFamily; fontSize: Style.font.caption
            horizontalPadding: 10; verticalPadding: 3
            onClicked: root.saveAlerts()
          }
        }
      }
    }

    // --- CONFIG FILES SECTION ---
    Rectangle {
      visible: root.section === "config"
      width: parent.width
      implicitHeight: cfgCol.implicitHeight + 20
      radius: Math.max(6, Style.cornerRadius)
      color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
      border.width: 1
      border.color: root.borderColor

      Column {
        id: cfgCol
        anchors.fill: parent
        anchors.margins: 10
        spacing: 10

        Repeater {
          model: [
            { label: "config.toml", key: "configFile" },
            { label: "cleanup.toml", key: "cleanupFile" },
            { label: "history.db", key: "databaseFile" }
          ]

          RowLayout {
            required property var modelData
            readonly property string filePath: (client && client.configPaths && client.configPaths[modelData.key])
              ? String(client.configPaths[modelData.key])
              : ""
            width: parent.width
            spacing: 8

            Column {
              Layout.fillWidth: true
              spacing: 1
              Text { text: modelData.label; color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; font.bold: true }
              Text { width: parent.width; text: filePath || "—"; color: root.dim; font.family: "monospace"; font.pixelSize: Style.font.caption; elide: Text.ElideMiddle }
            }

            Button {
              visible: modelData.key !== "databaseFile"
              text: root.t("action.open")
              enabled: filePath.length > 0
              bordered: true; foreground: root.foreground; accent: root.accent; fontFamily: root.fontFamily; fontSize: Style.font.caption
              horizontalPadding: 8; verticalPadding: 3
              onClicked: if (client && filePath) client.openPath(filePath)
            }
          }
        }
      }
    }
  }
}
