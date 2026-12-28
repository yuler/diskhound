import QtQuick
import QtQuick.Layouts
import qs.Commons
import "Helpers.js" as Helpers

// 24h hard-available headroom trajectory chart drawn on QML Canvas.
Column {
  id: root

  property var samples: []
  property var strings: null
  property color foreground: Color.foreground
  property color accent: Color.accent
  property color urgent: Color.urgent
  property color dim: Qt.darker(foreground, 1.45)
  property string fontFamily: Style.font.family
  property string level: "ok"

  spacing: Style.space(6)

  function t(key) {
    return strings ? strings.t(key) : key
  }

  readonly property var stats: {
    var list = Array.isArray(samples) ? samples : []
    if (list.length === 0) return { count: 0, min: 0, max: 0, delta: 0 }
    var minV = Number(list[0].hardAvailableBytes || 0)
    var maxV = minV
    for (var i = 1; i < list.length; i++) {
      var v = Number(list[i].hardAvailableBytes || 0)
      if (v < minV) minV = v
      if (v > maxV) maxV = v
    }
    var first = Number(list[0].hardAvailableBytes || 0)
    var last = Number(list[list.length - 1].hardAvailableBytes || 0)
    return { count: list.length, min: minV, max: maxV, delta: last - first }
  }

  readonly property color lineColor: Helpers.badgeColor(level, accent, urgent)

  onSamplesChanged: chartCanvas.requestPaint()
  onLineColorChanged: chartCanvas.requestPaint()

  RowLayout {
    width: parent.width
    spacing: Style.space(6)

    Text {
      textFormat: Text.PlainText
      text: root.t("chart.title")
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: true
      Layout.fillWidth: true
    }

    Text {
      visible: root.stats.count >= 2
      textFormat: Text.PlainText
      text: Helpers.formatSignedDelta(root.stats.delta)
      color: root.stats.delta < 0 ? root.urgent : root.accent
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: true
    }
  }

  Text {
    visible: root.stats.count < 2
    width: parent.width
    textFormat: Text.PlainText
    text: root.t("chart.empty")
    color: root.dim
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    wrapMode: Text.WordWrap
  }

  Item {
    visible: root.stats.count >= 2
    width: parent.width
    height: Style.space(76)

    Canvas {
      id: chartCanvas
      anchors.fill: parent
      antialiasing: true

      onWidthChanged: requestPaint()
      onHeightChanged: requestPaint()

      onPaint: {
        var ctx = getContext("2d")
        var w = width
        var h = height
        ctx.reset()
        ctx.clearRect(0, 0, w, h)

        var list = Array.isArray(root.samples) ? root.samples : []
        if (list.length < 2 || w <= 4 || h <= 4) return

        var padX = 2
        var padTop = 6
        var padBottom = 6
        var plotW = w - padX * 2
        var plotH = h - padTop - padBottom

        var minV = root.stats.min
        var maxV = root.stats.max
        var span = maxV - minV
        if (span < 1024 * 1024) {
          var mid = (minV + maxV) / 2
          minV = mid - 512 * 1024
          maxV = mid + 512 * 1024
          span = maxV - minV
        }

        // Subtle horizontal baseline
        ctx.strokeStyle = Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.12)
        ctx.lineWidth = 1
        ctx.beginPath()
        ctx.moveTo(padX, padTop + plotH)
        ctx.lineTo(padX + plotW, padTop + plotH)
        ctx.stroke()

        // Area fill
        var grad = ctx.createLinearGradient(0, padTop, 0, padTop + plotH)
        grad.addColorStop(0.0, Qt.rgba(root.lineColor.r, root.lineColor.g, root.lineColor.b, 0.28))
        grad.addColorStop(1.0, Qt.rgba(root.lineColor.r, root.lineColor.g, root.lineColor.b, 0.02))

        ctx.beginPath()
        for (var i = 0; i < list.length; i++) {
          var x = padX + (i / (list.length - 1)) * plotW
          var norm = (Number(list[i].hardAvailableBytes || 0) - minV) / span
          var y = padTop + plotH - norm * plotH
          if (i === 0) ctx.moveTo(x, y)
          else ctx.lineTo(x, y)
        }
        ctx.lineTo(padX + plotW, padTop + plotH)
        ctx.lineTo(padX, padTop + plotH)
        ctx.closePath()
        ctx.fillStyle = grad
        ctx.fill()

        // Trajectory stroke
        ctx.beginPath()
        for (var j = 0; j < list.length; j++) {
          var sx = padX + (j / (list.length - 1)) * plotW
          var snorm = (Number(list[j].hardAvailableBytes || 0) - minV) / span
          var sy = padTop + plotH - snorm * plotH
          if (j === 0) ctx.moveTo(sx, sy)
          else ctx.lineTo(sx, sy)
        }
        ctx.strokeStyle = root.lineColor
        ctx.lineWidth = 1.75
        ctx.lineJoin = "round"
        ctx.lineCap = "round"
        ctx.stroke()
      }
    }
  }

  RowLayout {
    visible: root.stats.count >= 2
    width: parent.width
    spacing: Style.space(8)

    Text {
      textFormat: Text.PlainText
      text: root.t("chart.min").arg(Helpers.formatBytes(root.stats.min))
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
    }

    Item { Layout.fillWidth: true }

    Text {
      textFormat: Text.PlainText
      text: root.t("chart.max").arg(Helpers.formatBytes(root.stats.max))
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
    }
  }
}
