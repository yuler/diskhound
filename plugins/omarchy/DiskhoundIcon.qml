import QtQuick
import qs.Commons
import "Helpers.js" as Helpers

// Mac-parity dynamic hound-platter vector icon rendered on QML Canvas.
// Mirrors `macos/Sources/DiskhoundApp/DynamicIconRenderer.swift`:
// - Geometric hound silhouette + eye
// - 4 concentric hard-drive platter rings with rotating radial slot cutout
// - Slender colored pointer core + center pivot dot
// - 10-segment threshold-anchored outer progress arc (7 green + 2 yellow + 1 red)
Item {
  id: root

  property real iconSize: Style.bar.iconSize
  property color color: Color.foreground
  property real progress: 0.0
  property string level: "ok"
  property bool appLogo: false

  implicitWidth: iconSize
  implicitHeight: iconSize
  width: iconSize
  height: iconSize

  onColorChanged: canvas.requestPaint()
  onProgressChanged: canvas.requestPaint()
  onLevelChanged: canvas.requestPaint()
  onIconSizeChanged: canvas.requestPaint()
  onAppLogoChanged: canvas.requestPaint()

  Canvas {
    id: canvas
    anchors.fill: parent
    antialiasing: true

    function drawWolfHead(ctx) {
      ctx.beginPath()
      ctx.moveTo(526, 287)
      ctx.quadraticCurveTo(486, 244, 424, 222)
      ctx.lineTo(424, 332)
      ctx.lineTo(342, 388)
      ctx.lineTo(324, 462)
      ctx.lineTo(206, 544)
      ctx.lineTo(254, 616)
      ctx.lineTo(290, 644)
      ctx.lineTo(414, 612)
      ctx.lineTo(466, 678)
      ctx.lineTo(444, 786)
      ctx.stroke()
    }

    function drawWolfEye(ctx) {
      ctx.beginPath()
      ctx.moveTo(384, 440)
      ctx.lineTo(432, 436)
      ctx.quadraticCurveTo(422, 470, 382, 476)
      ctx.closePath()
      ctx.fill()
    }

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
      if (w <= 0 || h <= 0) return

      var isMenuBar = !root.appLogo
      var markColor = root.appLogo ? "#ffffff" : String(root.color)
      var prog = Math.max(0.0, Math.min(1.0, Number(root.progress || 0)))
      var cx = 530.0
      var cy = 511.0
      var startDeg = -92.0
      var endDeg = 98.0
      var totalSpanDeg = endDeg - startDeg // 190 deg clockwise
      var pointerDeg = startDeg + prog * totalSpanDeg
      var pointerRad = pointerDeg * Math.PI / 180.0

      ctx.save()

      if (root.appLogo) {
        var sx = w / 824.0
        var sy = h / 824.0
        ctx.scale(sx, sy)
        ctx.translate(-100.0, -100.0)

        // Dark obsidian rounded tile
        var grad = ctx.createLinearGradient(512, 100, 512, 924)
        grad.addColorStop(0.0, "#25272a")
        grad.addColorStop(1.0, "#131517")
        roundedRectPath(ctx, 100, 100, 824, 824, 185)
        ctx.fillStyle = grad
        ctx.fill()
        ctx.strokeStyle = "rgba(255,255,255,0.13)"
        ctx.lineWidth = 4.0
        ctx.stroke()
      } else {
        // Tightly frame the mark (176..852, 184..840) to maximize small bar legibility
        var srcX = 176.0, srcY = 184.0, srcW = 676.0, srcH = 656.0
        var scale = Math.min(w / srcW, h / srcH)
        var dx = w / 2.0 - (srcX + srcW / 2.0) * scale
        var dy = h / 2.0 - (srcY + srcH / 2.0) * scale
        ctx.translate(dx, dy)
        ctx.scale(scale, scale)
      }

      var ringStroke = isMenuBar ? 35.0 : 29.5
      var wolfStroke = isMenuBar ? 38.0 : 31.0
      var cutoutWidth = isMenuBar ? 42.0 : 30.0

      // 1. Concentric platter rings
      ctx.strokeStyle = markColor
      ctx.fillStyle = markColor
      ctx.lineCap = "butt"
      ctx.lineJoin = "miter"
      ctx.miterLimit = 4.0
      ctx.lineWidth = ringStroke

      var fullRings = [62.0, 116.5]
      for (var i = 0; i < fullRings.length; i++) {
        ctx.beginPath()
        ctx.arc(cx, cy, fullRings[i], 0, Math.PI * 2.0, false)
        ctx.stroke()
      }

      ctx.beginPath()
      ctx.arc(cx, cy, 170.0, (-96.0 * Math.PI) / 180.0, (98.0 * Math.PI) / 180.0, false)
      ctx.stroke()

      ctx.beginPath()
      ctx.arc(cx, cy, 224.0, (-93.0 * Math.PI) / 180.0, (105.0 * Math.PI) / 180.0, false)
      ctx.stroke()

      // Punch rotating negative-space radial slot + center hub cutout
      ctx.save()
      ctx.globalCompositeOperation = root.appLogo ? "source-over" : "destination-out"
      ctx.fillStyle = root.appLogo ? "#1b1d20" : "#000000"
      ctx.strokeStyle = root.appLogo ? "#1b1d20" : "#000000"

      var hubClear = isMenuBar ? 42.0 : 44.0
      ctx.beginPath()
      ctx.arc(cx, cy, hubClear, 0, Math.PI * 2.0, false)
      ctx.fill()

      ctx.lineWidth = cutoutWidth
      ctx.lineCap = "butt"
      ctx.beginPath()
      ctx.moveTo(cx, cy)
      ctx.lineTo(cx + Math.cos(pointerRad) * 246.0, cy + Math.sin(pointerRad) * 246.0)
      ctx.stroke()
      ctx.restore()

      // Wolf head outline & eye (drawn after cutout so ear/neck remain crisp)
      ctx.strokeStyle = markColor
      ctx.fillStyle = markColor
      ctx.lineWidth = wolfStroke
      ctx.lineCap = "butt"
      ctx.lineJoin = "miter"
      drawWolfHead(ctx)
      drawWolfEye(ctx)

      // 2. Slender colored pointer core inside the radial slot
      var pColor = Helpers.zoneColor(root.level)
      var pointerCoreWidth = isMenuBar ? 19.0 : 12.0
      var pivotRadius = isMenuBar ? 23.0 : 16.0
      var needleLen = isMenuBar ? 248.0 : 246.0

      ctx.save()
      ctx.fillStyle = pColor
      ctx.strokeStyle = pColor
      ctx.lineWidth = pointerCoreWidth
      ctx.lineCap = "round"

      ctx.beginPath()
      ctx.arc(cx, cy, pivotRadius, 0, Math.PI * 2.0, false)
      ctx.fill()

      ctx.beginPath()
      ctx.moveTo(cx, cy)
      ctx.lineTo(cx + Math.cos(pointerRad) * needleLen, cy + Math.sin(pointerRad) * needleLen)
      ctx.stroke()
      ctx.restore()

      // 3. Outer 10-segment threshold-anchored progress arc (7 green + 2 yellow + 1 red)
      var segCount = 10
      var gapDeg = isMenuBar ? 5.0 : 4.4
      var segSpanDeg = (totalSpanDeg - gapDeg * (segCount - 1)) / segCount
      var arcRadius = isMenuBar ? 288.0 : 283.0
      var arcThickness = isMenuBar ? 50.0 : 39.0
      var unlitAlpha = isMenuBar ? 0.26 : 0.18

      ctx.save()
      ctx.lineWidth = arcThickness
      ctx.lineCap = "butt"

      for (var s = 0; s < segCount; s++) {
        var segStartDeg = startDeg + s * (segSpanDeg + gapDeg)
        var segEndDeg = segStartDeg + segSpanDeg
        var segStartRad = (segStartDeg * Math.PI) / 180.0
        var segEndRad = (segEndDeg * Math.PI) / 180.0
        var hex = Helpers.zoneColor(Helpers.segmentZone(s))

        ctx.strokeStyle = Helpers.hexWithAlpha(hex, unlitAlpha)
        ctx.beginPath()
        ctx.arc(cx, cy, arcRadius, segStartRad, segEndRad, false)
        ctx.stroke()

        var fill = Helpers.segmentFill(prog, s)
        if (fill > 0.001) {
          var litEndRad = ((segStartDeg + segSpanDeg * fill) * Math.PI) / 180.0
          ctx.strokeStyle = hex
          ctx.beginPath()
          ctx.arc(cx, cy, arcRadius, segStartRad, litEndRad, false)
          ctx.stroke()
        }
      }

      ctx.restore()
      ctx.restore()
    }
  }
}
