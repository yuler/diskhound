import QtQuick
import qs.Commons
import "Helpers.js" as Helpers

// 260° open-arc disk capacity gauge matching macOS HeadroomRingView
// (used in both the compact Popover and Dashboard Home tab).
Item {
  id: root

  property real ringSize: 86
  property real progress: 0
  property string valueText: "—"
  property string subtitle: ""
  property string level: "ok"
  property color foreground: Color.foreground
  property color dim: Qt.darker(foreground, 1.45)
  property string fontFamily: Style.font.family

  implicitWidth: ringSize
  implicitHeight: ringSize
  width: ringSize
  height: ringSize

  onProgressChanged: canvas.requestPaint()
  onLevelChanged: canvas.requestPaint()
  onForegroundChanged: canvas.requestPaint()
  onRingSizeChanged: canvas.requestPaint()

  Canvas {
    id: canvas
    anchors.fill: parent
    antialiasing: true

    onPaint: {
      var ctx = getContext("2d")
      var w = width
      var h = height
      ctx.reset()
      ctx.clearRect(0, 0, w, h)
      if (w <= 0 || h <= 0) return

      var cx = w / 2
      var cy = h / 2
      var lw = w >= 90 ? 4.0 : 3.5
      var r = Math.min(w, h) / 2 - lw / 2 - 2
      if (r <= 0) return

      // Mirror macOS HeadroomRingView: 260° clockwise arc starting at 140° (bottom-left).
      var startRad = 140.0 * Math.PI / 180.0
      var spanRad = 260.0 * Math.PI / 180.0
      var frac = Math.max(0, Math.min(1, Number(root.progress || 0)))

      ctx.lineWidth = lw
      ctx.lineCap = "round"

      // Dashed track
      ctx.strokeStyle = Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.18)
      if (typeof ctx.setLineDash === "function") {
        ctx.setLineDash([1.5, 7])
      }
      ctx.beginPath()
      ctx.arc(cx, cy, r, startRad, startRad + spanRad, false)
      ctx.stroke()

      // Solid active arc in semantic zone color
      if (typeof ctx.setLineDash === "function") {
        ctx.setLineDash([])
      }
      if (frac > 0.002) {
        ctx.strokeStyle = Helpers.zoneColor(root.level)
        ctx.beginPath()
        ctx.arc(cx, cy, r, startRad, startRad + spanRad * frac, false)
        ctx.stroke()
      }
    }
  }

  Column {
    anchors.centerIn: parent
    width: Math.max(0, root.ringSize - 26)
    spacing: 2

    Text {
      width: parent.width
      horizontalAlignment: Text.AlignHCenter
      textFormat: Text.PlainText
      text: root.valueText
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Math.max(11, Math.round(root.ringSize * 0.16))
      font.bold: true
      fontSizeMode: Text.HorizontalFit
      minimumPixelSize: 9
      elide: Text.ElideRight
    }

    Text {
      visible: root.subtitle.length > 0
      width: parent.width
      horizontalAlignment: Text.AlignHCenter
      textFormat: Text.PlainText
      text: root.subtitle
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Math.max(8, Math.round(root.ringSize * 0.105))
      elide: Text.ElideRight
    }
  }
}
