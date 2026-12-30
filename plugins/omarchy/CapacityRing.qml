import QtQuick
import qs.Commons
import "Helpers.js" as Helpers

// Circular disk capacity ring (used in both the compact Popover and Dashboard Home tab).
Item {
  id: root

  property real ringSize: 78
  property real usedPct: 0
  property string level: "ok"
  property color foreground: Color.foreground
  property color dim: Qt.darker(foreground, 1.45)
  property string fontFamily: Style.font.family
  property string subtitle: ""

  implicitWidth: ringSize
  implicitHeight: ringSize
  width: ringSize
  height: ringSize

  onUsedPctChanged: canvas.requestPaint()
  onLevelChanged: canvas.requestPaint()
  onForegroundChanged: canvas.requestPaint()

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
      var lw = Math.max(5, w * 0.095)
      var r = Math.min(w, h) / 2 - lw / 2 - 1
      var start = -Math.PI / 2
      var frac = Math.max(0, Math.min(1, Number(root.usedPct || 0) / 100.0))

      // Track
      ctx.strokeStyle = Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.14)
      ctx.lineWidth = lw
      ctx.lineCap = "round"
      ctx.beginPath()
      ctx.arc(cx, cy, r, 0, Math.PI * 2, false)
      ctx.stroke()

      // Active arc
      if (frac > 0.002) {
        ctx.strokeStyle = Helpers.zoneColor(root.level)
        ctx.beginPath()
        ctx.arc(cx, cy, r, start, start + Math.PI * 2 * frac, false)
        ctx.stroke()
      }
    }
  }

  Column {
    anchors.centerIn: parent
    spacing: 0

    Text {
      anchors.horizontalCenter: parent.horizontalCenter
      textFormat: Text.PlainText
      text: Math.round(Number(root.usedPct || 0)) + "%"
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Math.max(12, Math.round(root.ringSize * 0.22))
      font.bold: true
    }

    Text {
      visible: root.subtitle.length > 0
      anchors.horizontalCenter: parent.horizontalCenter
      textFormat: Text.PlainText
      text: root.subtitle
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Math.max(9, Math.round(root.ringSize * 0.13))
    }
  }
}
