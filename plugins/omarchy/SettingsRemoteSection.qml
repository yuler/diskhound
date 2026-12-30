import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons
import qs.Ui
import "Helpers.js" as Helpers

// Settings section: Remote E2EE sync, Relay URL, Vault pairing (Create / Join / QR / Copy),
// Sync Now, Paired Devices list with Revoke, and Unpair.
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

  contentWidth: width
  contentHeight: col.implicitHeight
  clip: true
  boundsBehavior: Flickable.StopAtBounds
  ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

  property bool copiedHint: false

  function t(key) {
    return strings ? strings.t(key) : key
  }

  readonly property bool isPaired: client !== null && client.remoteStatus !== null && client.remoteStatus.paired === true
  readonly property var remoteCfg: (client && client.config && client.config.remote) ? client.config.remote : ({})

  function syncRelay() {
    if (remoteCfg && remoteCfg.relayURL) {
      relayField.text = String(remoteCfg.relayURL)
    }
  }

  Component.onCompleted: syncRelay()
  Connections {
    target: root.client
    function onConfigChanged() { root.syncRelay() }
    function onRemoteQrMatrixChanged() { qrCanvas.requestPaint() }
  }

  function updateRemoteFlag(key, value) {
    if (!client || !client.config) return
    var next = JSON.parse(JSON.stringify(client.config))
    if (!next.remote) next.remote = {}
    next.remote[key] = value
    client.saveConfig(next)
  }

  function saveRelayUrl() {
    if (!client || !client.config) return
    var next = JSON.parse(JSON.stringify(client.config))
    if (!next.remote) next.remote = {}
    var url = relayField.text.trim()
    next.remote.relayURL = url.length > 0 ? url : "https://relay.diskhound.yuler.dev"
    client.saveConfig(next)
  }

  Column {
    id: col
    width: root.width
    spacing: 10

    Text {
      textFormat: Text.PlainText
      text: root.t("settings.remote")
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      font.bold: true
    }

    // Remote flags + Relay URL card
    Rectangle {
      width: parent.width
      implicitHeight: flagsCol.implicitHeight + 20
      radius: Math.max(6, Style.cornerRadius)
      color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
      border.width: 1
      border.color: root.borderColor

      Column {
        id: flagsCol
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8

        RowLayout {
          width: parent.width
          Text { text: root.t("remote.enable"); color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; Layout.fillWidth: true }
          Button {
            text: root.remoteCfg.enabled ? root.t("common.on") : root.t("common.off")
            bordered: true; selected: Boolean(root.remoteCfg.enabled)
            foreground: root.foreground; accent: root.accent; fontFamily: root.fontFamily; fontSize: Style.font.caption
            horizontalPadding: 10; verticalPadding: 3
            onClicked: root.updateRemoteFlag("enabled", !Boolean(root.remoteCfg.enabled))
          }
        }

        RowLayout {
          width: parent.width
          Text { text: root.t("remote.allowCleanup"); color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; Layout.fillWidth: true }
          Button {
            text: root.remoteCfg.remoteControl ? root.t("common.on") : root.t("common.off")
            bordered: true; selected: Boolean(root.remoteCfg.remoteControl)
            foreground: root.foreground; accent: root.accent; fontFamily: root.fontFamily; fontSize: Style.font.caption
            horizontalPadding: 10; verticalPadding: 3
            onClicked: root.updateRemoteFlag("remoteControl", !Boolean(root.remoteCfg.remoteControl))
          }
        }

        RowLayout {
          width: parent.width
          Text { text: root.t("remote.alwaysOn"); color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; Layout.fillWidth: true }
          Button {
            text: root.remoteCfg.alwaysOn ? root.t("common.on") : root.t("common.off")
            bordered: true; selected: Boolean(root.remoteCfg.alwaysOn)
            foreground: root.foreground; accent: root.accent; fontFamily: root.fontFamily; fontSize: Style.font.caption
            horizontalPadding: 10; verticalPadding: 3
            onClicked: root.updateRemoteFlag("alwaysOn", !Boolean(root.remoteCfg.alwaysOn))
          }
        }

        RowLayout {
          width: parent.width
          spacing: 6
          Text { text: root.t("remote.relayURL"); color: root.dim; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
          TextField {
            id: relayField
            Layout.fillWidth: true
            placeholderText: "https://relay.diskhound.yuler.dev"
            color: root.foreground; font.family: "monospace"; font.pixelSize: Style.font.caption
            background: Rectangle { radius: 4; color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06); border.width: 1; border.color: root.borderColor }
          }
          Button {
            text: root.t("action.save")
            bordered: true; foreground: root.foreground; accent: root.accent; fontFamily: root.fontFamily; fontSize: Style.font.caption
            horizontalPadding: 8; verticalPadding: 3
            onClicked: root.saveRelayUrl()
          }
        }
      }
    }

    // Pairing & Vault card
    Rectangle {
      width: parent.width
      implicitHeight: pairCol.implicitHeight + 20
      radius: Math.max(6, Style.cornerRadius)
      color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
      border.width: 1
      border.color: root.borderColor

      Column {
        id: pairCol
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8

        RowLayout {
          width: parent.width
          spacing: 6

          Rectangle {
            width: 7; height: 7; radius: 3.5
            color: root.isPaired ? Helpers.ZONE_OK : root.dim
          }

          Text {
            text: root.isPaired ? root.t("remote.paired") : root.t("remote.notPaired")
            color: root.isPaired ? Helpers.ZONE_OK : root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            font.bold: true
          }

          Text {
            visible: root.isPaired && client && client.remoteStatus && client.remoteStatus.deviceId
            text: (client && client.remoteStatus && client.remoteStatus.deviceId)
              ? String(client.remoteStatus.deviceId).slice(0, 8)
              : ""
            color: root.dim
            font.family: "monospace"
            font.pixelSize: Style.font.caption
          }

          Item { Layout.fillWidth: true }

          Button {
            visible: !root.isPaired
            text: root.t("remote.createVault")
            enabled: client !== null && !client.remoteBusy
            bordered: true; selected: true
            foreground: root.foreground; accent: root.accent; fontFamily: root.fontFamily; fontSize: Style.font.caption
            horizontalPadding: 8; verticalPadding: 3
            onClicked: if (client) client.createRemoteVault(relayField.text.trim())
          }

          Button {
            visible: root.isPaired
            text: root.t("remote.syncNow")
            enabled: client !== null && !client.remoteBusy
            bordered: true; foreground: root.foreground; accent: root.accent; fontFamily: root.fontFamily; fontSize: Style.font.caption
            horizontalPadding: 8; verticalPadding: 3
            onClicked: if (client) client.syncRemoteNow()
          }

          Button {
            visible: root.isPaired
            text: root.t("remote.showQR")
            enabled: client !== null && !client.remoteBusy
            bordered: true; foreground: root.foreground; accent: root.accent; fontFamily: root.fontFamily; fontSize: Style.font.caption
            horizontalPadding: 8; verticalPadding: 3
            onClicked: if (client) client.mintRemotePairingUri()
          }

          Button {
            visible: root.isPaired
            text: root.t("remote.unpair")
            enabled: client !== null && !client.remoteBusy
            bordered: true; foreground: root.urgent; accent: root.urgent; fontFamily: root.fontFamily; fontSize: Style.font.caption
            horizontalPadding: 8; verticalPadding: 3
            onClicked: if (client) client.unpairRemoteVault()
          }
        }

        // Join existing vault via URI when unpaired
        RowLayout {
          visible: !root.isPaired
          width: parent.width
          spacing: 6
          TextField {
            id: joinUriField
            Layout.fillWidth: true
            placeholderText: "diskhound://pair?..."
            color: root.foreground; font.family: "monospace"; font.pixelSize: Style.font.caption
            background: Rectangle { radius: 4; color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06); border.width: 1; border.color: root.borderColor }
          }
          Button {
            text: root.t("remote.join")
            enabled: client !== null && !client.remoteBusy && joinUriField.text.trim().length > 0
            bordered: true; foreground: root.foreground; accent: root.accent; fontFamily: root.fontFamily; fontSize: Style.font.caption
            horizontalPadding: 8; verticalPadding: 3
            onClicked: {
              if (client) client.joinRemoteVault(joinUriField.text)
              joinUriField.text = ""
            }
          }
        }

        // Pairing QR + Copy URI box
        RowLayout {
          visible: client !== null && client.remotePairingUri.length > 0
          width: parent.width
          spacing: 12

          Rectangle {
            visible: client !== null && Array.isArray(client.remoteQrMatrix) && client.remoteQrMatrix.length > 0
            width: 108
            height: 108
            radius: 4
            color: "#ffffff"

            Canvas {
              id: qrCanvas
              anchors.fill: parent
              anchors.margins: 4
              onPaint: {
                var ctx = getContext("2d")
                ctx.reset()
                ctx.fillStyle = "#ffffff"
                ctx.fillRect(0, 0, width, height)
                var rows = (client && Array.isArray(client.remoteQrMatrix)) ? client.remoteQrMatrix : []
                if (rows.length === 0) return
                var n = rows.length
                var cell = Math.min(width, height) / n
                ctx.fillStyle = "#000000"
                for (var r = 0; r < n; r++) {
                  var row = rows[r]
                  for (var c = 0; c < row.length; c++) {
                    if (row[c]) ctx.fillRect(c * cell, r * cell, Math.ceil(cell), Math.ceil(cell))
                  }
                }
              }
            }
          }

          Column {
            Layout.fillWidth: true
            spacing: 6

            Text {
              width: parent.width
              textFormat: Text.PlainText
              text: client ? client.remotePairingUri : ""
              color: root.dim
              font.family: "monospace"
              font.pixelSize: Style.font.caption
              wrapMode: Text.WrapAnywhere
              maximumLineCount: 4
              elide: Text.ElideRight
            }

            Button {
              text: root.copiedHint ? root.t("remote.copied") : root.t("remote.copyUri")
              bordered: true; foreground: root.foreground; accent: root.accent; fontFamily: root.fontFamily; fontSize: Style.font.caption
              horizontalPadding: 8; verticalPadding: 3
              onClicked: {
                if (client) client.copyToClipboard(client.remotePairingUri)
                root.copiedHint = true
                copyResetTimer.restart()
              }
            }
          }
        }

        Timer {
          id: copyResetTimer
          interval: 2000
          onTriggered: root.copiedHint = false
        }

        // Paired devices list
        Column {
          visible: root.isPaired && client !== null && Array.isArray(client.remoteDevices) && client.remoteDevices.length > 0
          width: parent.width
          spacing: 4

          Rectangle { width: parent.width; height: 1; color: root.borderColor }

          Text {
            text: root.t("remote.devices")
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Repeater {
            model: (client && Array.isArray(client.remoteDevices)) ? client.remoteDevices : []

            RowLayout {
              required property var modelData
              width: parent.width
              spacing: 6

              Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: String(modelData.name || modelData.deviceId || "Device")
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
              }

              Text {
                textFormat: Text.PlainText
                text: String(modelData.deviceId || "").slice(0, 8)
                color: root.dim
                font.family: "monospace"
                font.pixelSize: Style.font.caption
              }

              Button {
                text: root.t("remote.revoke")
                enabled: client !== null && !client.remoteBusy
                bordered: true; foreground: root.urgent; accent: root.urgent; fontFamily: root.fontFamily; fontSize: Style.font.caption
                horizontalPadding: 6; verticalPadding: 2
                onClicked: if (client && modelData.deviceId) client.revokeRemoteDevice(modelData.deviceId)
              }
            }
          }
        }
      }
    }

    Text {
      visible: client !== null && client.remoteMessage.length > 0
      width: parent.width
      textFormat: Text.PlainText
      text: client ? client.remoteMessage : ""
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      wrapMode: Text.WordWrap
    }
  }
}
