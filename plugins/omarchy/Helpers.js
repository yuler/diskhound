.pragma library

// Formatting, gauge math, and semantic color helpers for the Diskhound Omarchy plugin.

// Mac Diskhound semantic zone palette (#4EDC80 / #F5B727 / #FF453A)
var ZONE_OK = "#4EDC80"
var ZONE_WARNING = "#F5B727"
var ZONE_CRITICAL = "#FF453A"

function neutralizeMarkup(text) {
  if (text === undefined || text === null) return ""
  return String(text)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
}

function zoneColor(zone) {
  var z = String(zone || "ok").toLowerCase()
  if (z === "critical") return ZONE_CRITICAL
  if (z === "warning") return ZONE_WARNING
  return ZONE_OK
}

function segmentZone(idx) {
  if (idx < 7) return "ok"
  if (idx < 9) return "warning"
  return "critical"
}

// Mirrors macOS `DiskGaugeState.evaluate`:
// Maps disk usage onto [0.0, 1.0] anchored at warningGB (0.70) and criticalGB (0.90).
function evaluateGauge(snapshot, warningGB, criticalGB) {
  if (!snapshot) return { progress: 0.0, level: "ok" }
  var totalBytes = Number(snapshot.totalBytes || 0)
  var availBytes = Number(snapshot.hardAvailableBytes || 0)
  if (!isFinite(totalBytes) || totalBytes <= 0 || !isFinite(availBytes)) {
    return { progress: 0.0, level: "ok" }
  }
  var totalGB = totalBytes / 1e9
  var avail = Math.min(totalGB, Math.max(0.0, availBytes / 1e9))
  var crit = Math.max(0.0, isFinite(Number(criticalGB)) ? Number(criticalGB) : 5.0)
  var warn = Math.max(crit, isFinite(Number(warningGB)) ? Number(warningGB) : 10.0)

  var level = "ok"
  if (avail <= crit) level = "critical"
  else if (avail <= warn) level = "warning"

  var greenEnd = 0.70
  var yellowEnd = 0.90
  var progress = 0.0

  if (avail > warn) {
    var greenSpan = totalGB - warn
    if (greenSpan > 0) {
      var usedBeforeWarn = Math.max(0.0, totalGB - avail)
      var t = Math.min(1.0, Math.max(0.0, usedBeforeWarn / greenSpan))
      progress = t * greenEnd
    }
  } else if (avail > crit) {
    var yellowSpan = warn - crit
    if (yellowSpan > 0) {
      var t2 = Math.min(1.0, Math.max(0.0, (warn - avail) / yellowSpan))
      progress = greenEnd + t2 * (yellowEnd - greenEnd)
    } else {
      progress = greenEnd
    }
  } else {
    if (crit > 0) {
      var t3 = Math.min(1.0, Math.max(0.0, (crit - avail) / crit))
      progress = yellowEnd + t3 * (1.0 - yellowEnd)
    } else {
      progress = 1.0
    }
  }

  return {
    progress: Math.min(1.0, Math.max(0.0, progress)),
    level: level
  }
}

function segmentFill(progress, idx) {
  var start = idx / 10.0
  var end = (idx + 1) / 10.0
  if (progress <= start) return 0.0
  if (progress >= end) return 1.0
  return (progress - start) / (end - start)
}

function formatBytes(bytes, unitMode) {
  var n = Number(bytes || 0)
  if (!isFinite(n)) return "0 B"
  var neg = n < 0
  var abs = Math.abs(n)
  var prefix = neg ? "-" : ""
  var binary = String(unitMode || "decimal") === "binary"
  var base = binary ? 1024.0 : 1000.0
  var units = binary ? ["B", "KiB", "MiB", "GiB", "TiB"] : ["B", "KB", "MB", "GB", "TB"]
  if (abs < base) return prefix + Math.round(abs) + " " + units[0]
  if (abs < base * base) return prefix + (abs / base).toFixed(1) + " " + units[1]
  if (abs < base * base * base) return prefix + (abs / (base * base)).toFixed(1) + " " + units[2]
  if (abs < base * base * base * base) return prefix + (abs / (base * base * base)).toFixed(1) + " " + units[3]
  return prefix + (abs / (base * base * base * base)).toFixed(2) + " " + units[4]
}

function formatCompactGB(bytes, unitMode) {
  var n = Number(bytes || 0)
  if (!isFinite(n) || n < 0) return "—"
  var binary = String(unitMode || "decimal") === "binary"
  var kb = binary ? 1024.0 : 1000.0
  var mb = kb * kb
  var gb = mb * kb
  var tb = gb * kb
  if (n < gb) {
    return (n / mb).toFixed(0) + (binary ? "Mi" : "M")
  }
  if (n >= tb) {
    return (n / tb).toFixed(1) + (binary ? "Ti" : "T")
  }
  var val = n / gb
  return (val >= 100 ? val.toFixed(0) : val.toFixed(1)) + (binary ? " GiB" : " GB")
}

function formatSignedDelta(bytes, unitMode) {
  var n = Number(bytes || 0)
  if (!isFinite(n) || Math.abs(n) < 1000) return "0 B"
  var sign = n > 0 ? "+" : "-"
  return sign + formatBytes(Math.abs(n), unitMode)
}

function usedPercentage(snapshot) {
  if (!snapshot) return 0
  var total = Number(snapshot.totalBytes || 0)
  var avail = Number(snapshot.hardAvailableBytes || 0)
  if (total <= 0) return 0
  var pct = ((total - avail) / total) * 100.0
  return Math.max(0, Math.min(100, pct))
}

function levelColor(level, foreground, accent, urgent) {
  var lv = String(level || "ok").toLowerCase()
  if (lv === "critical") return ZONE_CRITICAL
  if (lv === "warning") return ZONE_WARNING
  return foreground
}

function badgeColor(level, accent, urgent) {
  return zoneColor(level)
}

function riskColor(risk, dim, urgent) {
  var r = String(risk || "safe").toLowerCase()
  if (r === "caution") return ZONE_CRITICAL
  if (r === "moderate") return ZONE_WARNING
  return dim
}

function requiresSudo(command) {
  var cmd = String(command || "").trim()
  return /(^|[;&|]\s*)sudo(\s|$)/.test(cmd)
}

function hexWithAlpha(hex, alpha) {
  var h = String(hex || "#4EDC80").replace("#", "")
  if (h.length !== 6) return "rgba(78,220,128," + alpha + ")"
  var r = parseInt(h.slice(0, 2), 16)
  var g = parseInt(h.slice(2, 4), 16)
  var b = parseInt(h.slice(4, 6), 16)
  return "rgba(" + r + "," + g + "," + b + "," + alpha + ")"
}
