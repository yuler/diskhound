import QtQuick
import QtQuick.Layouts
import qs.Commons

// Dashboard Settings tab (Mac-parity 6-section sidebar):
// General, Monitoring, Folders, Alerts, Remote, Config.
RowLayout {
  id: root

  property var client: null
  property var strings: null
  property string section: "general"
  property color foreground: Color.foreground
  property color accent: Color.accent
  property color urgent: Color.urgent
  property color dim: Qt.darker(foreground, 1.45)
  property color borderColor: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.16)
  property string fontFamily: Style.font.family

  signal sectionSelected(string sec)

  readonly property var sectionIds: ["general", "monitoring", "directories", "alerts", "remote", "config"]

  function moveSection(delta) {
    var idx = sectionIds.indexOf(root.section)
    if (idx < 0) idx = 0
    var next = Math.max(0, Math.min(sectionIds.length - 1, idx + delta))
    if (sectionIds[next] !== root.section) {
      root.sectionSelected(sectionIds[next])
    }
  }

  spacing: 0

  function t(key) {
    return strings ? strings.t(key) : key
  }

  // Left navigation sidebar
  Column {
    Layout.preferredWidth: 138
    Layout.fillHeight: true
    Layout.rightMargin: 10
    spacing: 2

    Text {
      text: root.t("settings.groupApp")
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      leftPadding: 10
      topPadding: 4
      bottomPadding: 4
    }

    Repeater {
      model: [{ id: "general", key: "settings.general" }]
      delegate: sidebarItem
    }

    Text {
      text: "Diskhound"
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      leftPadding: 10
      topPadding: 12
      bottomPadding: 4
    }

    Repeater {
      model: [
        { id: "monitoring", key: "settings.monitoring" },
        { id: "directories", key: "settings.directories" },
        { id: "alerts", key: "settings.alerts" },
        { id: "remote", key: "settings.remote" },
        { id: "config", key: "settings.config" }
      ]
      delegate: sidebarItem
    }
  }

  Component {
    id: sidebarItem
    Rectangle {
      required property var modelData
      readonly property bool active: root.section === modelData.id
      width: 138
      height: 30
      radius: 6
      color: active ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.2) : "transparent"

      Text {
        anchors.verticalCenter: parent.verticalCenter
        anchors.left: parent.left
        anchors.leftMargin: 10
        textFormat: Text.PlainText
        text: root.t(modelData.key)
        color: active ? root.foreground : root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        font.weight: active ? Font.DemiBold : Font.Normal
      }

      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: root.sectionSelected(modelData.id)
      }
    }
  }

  // Vertical hairline divider
  Rectangle {
    Layout.preferredWidth: 1
    Layout.fillHeight: true
    color: root.borderColor
  }

  // Right content pane
  Item {
    Layout.fillWidth: true
    Layout.fillHeight: true
    Layout.leftMargin: 16

    SettingsGeneralMonitoring {
      anchors.fill: parent
      visible: root.section === "general" || root.section === "monitoring"
      section: root.section
      client: root.client
      strings: root.strings
      foreground: root.foreground
      accent: root.accent
      urgent: root.urgent
      dim: root.dim
      borderColor: root.borderColor
      fontFamily: root.fontFamily
    }

    SettingsFoldersAlertsConfig {
      anchors.fill: parent
      visible: root.section === "directories" || root.section === "alerts" || root.section === "config"
      section: root.section
      client: root.client
      strings: root.strings
      foreground: root.foreground
      accent: root.accent
      urgent: root.urgent
      dim: root.dim
      borderColor: root.borderColor
      fontFamily: root.fontFamily
    }

    SettingsRemoteSection {
      anchors.fill: parent
      visible: root.section === "remote"
      client: root.client
      strings: root.strings
      foreground: root.foreground
      accent: root.accent
      urgent: root.urgent
      dim: root.dim
      borderColor: root.borderColor
      fontFamily: root.fontFamily
    }
  }
}
