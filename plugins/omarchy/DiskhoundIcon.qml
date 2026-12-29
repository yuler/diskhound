import QtQuick
import qs.Commons

// Minimal hard-drive + headroom gauge icon drawn on Canvas so it stays
// crisp at any DPI and follows the active Omarchy theme color.
Item {
  id: root

  property real iconSize: Style.bar.iconCanvas
  property color color: Color.foreground
  property string level: "ok"

  implicitWidth: iconSize
  implicitHeight: iconSize
  width: iconSize
  height: iconSize

  onColorChanged: canvas.requestPaint()
  onLevelChanged: canvas.requestPaint()
  onIconSizeChanged: canvas.requestPaint()

  Canvas {
    id: canvas
    anchors.fill: parent
    antialiasing: true
    renderStrategy: Canvas.Threaded

    function roundedRectPath(ctx, x, y, w, h, r) {
      var rr = Math.min(r, w / 2, h / 2)
      ctx.beginPath()
      ctx.moveTo(x + rr, y)
      ctx.lineTo(x + w - rr, y)
      ctx.quadraticCurveTo(x + w, y, x + w, y + rr)
      ctx.lineTo(x + w, y + h - rr)
      ctx.quadraticCurveTo(x + w, y + h, x + w - rr, y + h)
      ctx.lineTo(x + rr, y + h)
      ctx.quadraticCurveTo(x, y + h, x, y + h - rr)
      ctx.lineTo(x, y + rr)
      ctx.quadraticCurveTo(x, y, x + rr, y)
      ctx.closePath()
    }

    onPaint: {
      var ctx = getContext("2d")
      var w = width
      var h = height
      ctx.reset()
      ctx.clearRect(0, 0, w, h)

      var s = Math.min(w, h)
      var ox = (w - s) / 2
      var oy = (h - s) / 2
      var lw = Math.max(1.2, s * 0.085)

      ctx.strokeStyle = root.color
      ctx.fillStyle = root.color
      ctx.lineCap = "round"
      ctx.lineJoin = "round"
      ctx.lineWidth = lw

      // Drive chassis
      var bx = ox + s * 0.14
      var by = oy + s * 0.18
      var bw = s * 0.72
      var bh = s * 0.64
      var br = s * 0.12
      roundedRectPath(ctx, bx, by, bw, bh, br)
      ctx.stroke()

      // Lower front bezel divider
      var divY = by + bh * 0.60
      ctx.beginPath()
      ctx.moveTo(bx + lw * 0.4, divY)
      ctx.lineTo(bx + bw - lw * 0.4, divY)
      ctx.stroke()

      // Status LED dot on lower-right bezel
      var ledR = Math.max(1.1, s * 0.055)
      ctx.beginPath()
      ctx.arc(bx + bw * 0.78, by + bh * 0.80, ledR, 0, Math.PI * 2)
      ctx.fill()

      // Activity line on lower-left bezel
      ctx.beginPath()
      ctx.moveTo(bx + bw * 0.18, by + bh * 0.80)
      ctx.lineTo(bx + bw * 0.46, by + bh * 0.80)
      ctx.stroke()
    }
  }
}
