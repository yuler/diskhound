import QtQuick
import QtQuick.Layouts
import qs.Commons
import "Helpers.js" as Helpers

// Top watched directories leaderboard with current size, 24h growth delta,
// and WARN tag when exceeding configured warnMB.
Column {
  id: root

  property var directories: []
  property var warnMap: ({})
  property var strings: null
  property color foreground: Color.foreground
  property color accent: Color.accent
  property color urgent: Color.urgent
  property color dim: Qt.darker(foreground, 1.45)
  property string fontFamily: Style.font.family

  spacing: Style.space(6)

  function t(key) {
    return strings ? strings.t(key) : key
  }

  readonly property var visibleDirs: {
    var list = Array.isArray(directories) ? directories : []
    var out = []
    for (var i = 0; i < list.length && out.length < 6; i++) {
      if (list[i] && list[i].exists) out.push(list[i])
    }
    return out
  }

  function isOverWarn(dir) {
    if (!dir || !warnMap) return false
    var warnMB = warnMap[String(dir.path || "")]
    if (!warnMB || warnMB <= 0) return false
    return Number(dir.currentBytes || 0) >= warnMB * 1000000
  }

  Text {
    textFormat: Text.PlainText
    text: root.t("dirs.title")
    color: root.dim
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    font.bold: true
  }

  Text {
    visible: root.visibleDirs.length === 0
    width: parent.width
    textFormat: Text.PlainText
    text: root.t("dirs.empty")
    color: root.dim
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    wrapMode: Text.WordWrap
  }

  Repeater {
    model: root.visibleDirs

    RowLayout {
      required property var modelData
      width: root.width
      spacing: Style.space(6)

      readonly property bool overWarn: root.isOverWarn(modelData)
      readonly property real deltaBytes: Number(modelData.delta24hBytes || 0)

      Text {
        textFormat: Text.PlainText
        text: String(modelData.label || modelData.path || "")
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        elide: Text.ElideRight
        Layout.fillWidth: true
      }

      Rectangle {
        visible: overWarn
        implicitWidth: warnLbl.implicitWidth + Style.space(8)
        implicitHeight: warnLbl.implicitHeight + Style.space(2)
        radius: Math.min(2, Style.cornerRadius)
        color: Qt.rgba(root.urgent.r, root.urgent.g, root.urgent.b, 0.2)

        Text {
          id: warnLbl
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: root.t("dirs.warn")
          color: root.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          font.bold: true
        }
      }

      Text {
        textFormat: Text.PlainText
        text: modelData.hasBaseline
          ? Helpers.formatSignedDelta(deltaBytes)
          : root.t("dirs.noBaseline")
        color: !modelData.hasBaseline
          ? root.dim
          : (deltaBytes > 1000 ? "#f59e0b" : (deltaBytes < -1000 ? root.accent : root.dim))
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        horizontalAlignment: Text.AlignRight
        Layout.minimumWidth: Style.space(64)
      }

      Text {
        textFormat: Text.PlainText
        text: Helpers.formatBytes(modelData.currentBytes)
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        horizontalAlignment: Text.AlignRight
        Layout.minimumWidth: Style.space(62)
      }
    }
  }
}
