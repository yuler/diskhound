.pragma library

// Formatting and color helpers for the Diskhound Omarchy plugin.

function neutralizeMarkup(text) {
  if (text === undefined || text === null) return ""
  return String(text)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
}

function formatBytes(bytes) {
  var n = Number(bytes || 0)
  if (!isFinite(n)) return "0 B"
  var neg = n < 0
  var abs = Math.abs(n)
  var prefix = neg ? "-" : ""
  if (abs < 1000) return prefix + Math.round(abs) + " B"
  if (abs < 1e6) return prefix + (abs / 1e3).toFixed(1) + " KB"
  if (abs < 1e9) return prefix + (abs / 1e6).toFixed(1) + " MB"
  if (abs < 1e12) return prefix + (abs / 1e9).toFixed(1) + " GB"
  return prefix + (abs / 1e12).toFixed(2) + " TB"
}

function formatCompactGB(bytes) {
  var n = Number(bytes || 0)
  if (!isFinite(n) || n < 0) return "—"
  if (n < 1e9) {
    return (n / 1e6).toFixed(0) + "M"
  }
  if (n >= 1e12) {
    return (n / 1e12).toFixed(1) + "T"
  }
  var gb = n / 1e9
  return (gb >= 100 ? gb.toFixed(0) : gb.toFixed(1)) + " GB"
}

function formatSignedDelta(bytes) {
  var n = Number(bytes || 0)
  if (!isFinite(n) || Math.abs(n) < 1000) return "0 B"
  var sign = n > 0 ? "+" : "-"
  return sign + formatBytes(Math.abs(n))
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
  if (lv === "critical") return urgent
  if (lv === "warning") return "#f59e0b"
  return foreground
}

function badgeColor(level, accent, urgent) {
  var lv = String(level || "ok").toLowerCase()
  if (lv === "critical") return urgent
  if (lv === "warning") return "#f59e0b"
  return accent
}

function riskColor(risk, dim, urgent) {
  var r = String(risk || "safe").toLowerCase()
  if (r === "caution") return urgent
  if (r === "moderate") return "#f59e0b"
  return dim
}
