import QtQuick
import Quickshell
import Quickshell.Io

// Manages diskhound CLI discovery, one-shot --json commands, and live
// daemon.sock NDJSON event streaming via daemon_bridge.py.
Item {
  id: root

  property string pluginDir: ""
  property string customCliPath: ""
  property bool panelOpen: false

  // CLI discovery
  property string cliPath: ""
  property bool cliAvailable: false
  property bool cliChecked: false
  property string cliError: ""

  // Daemon state
  property bool daemonConnected: false
  property var daemonStatus: null

  // Snapshot & status state
  property string level: "ok"
  property var snapshot: null
  property real warningGB: 10.0
  property real criticalGB: 5.0
  property var watchedDirectories: []
  property var dirWarnMap: ({})

  // 24h history & cleanup recipes
  property var historySamples: []
  property var cleanupRecipes: []

  // Action states
  property bool scanning: false
  property bool loadingCleanups: false
  property string runningRecipeId: ""
  property var recipeFeedback: ({})
  property string lastError: ""

  signal stateUpdated()

  Component.onCompleted: checkCli()

  onCustomCliPathChanged: {
    if (cliChecked) checkCli()
  }

  onPanelOpenChanged: {
    if (panelOpen && cliAvailable) {
      refreshPanel()
    }
  }

  // Fallback periodic refresh when the daemon socket is not connected.
  Timer {
    id: fallbackPollTimer
    interval: 60000
    repeat: true
    running: root.cliAvailable && !root.daemonConnected
    onTriggered: {
      root.refreshStatus()
      if (root.panelOpen) root.refreshHistory()
    }
  }

  Timer {
    id: bridgeRestartTimer
    interval: 4000
    repeat: false
    onTriggered: {
      if (!bridgeProc.running && root.pluginDir !== "") {
        bridgeProc.running = true
      }
    }
  }

  // Long-lived Unix socket NDJSON watcher (daemon_bridge.py)
  Process {
    id: bridgeProc
    command: ["python3", "-u", root.pluginDir + "/daemon_bridge.py"]
    running: root.pluginDir !== ""
    stdout: SplitParser {
      onRead: function(line) {
        var trimmed = String(line || "").trim()
        if (!trimmed) return
        var msg = null
        try { msg = JSON.parse(trimmed) } catch (e) { return }
        if (!msg || typeof msg !== "object") return

        if (msg.kind === "daemon") {
          root.daemonConnected = msg.connected === true
          if (root.cliAvailable) {
            root.refreshDaemonStatus()
            if (root.daemonConnected) {
              root.refreshStatus()
              if (root.panelOpen) root.refreshHistory()
            }
          }
        } else if (msg.kind === "event" && msg.event) {
          root._handleDaemonEvent(msg.event)
        }
      }
    }
    onExited: function() {
      root.daemonConnected = false
      bridgeRestartTimer.start()
    }
  }

  function _handleDaemonEvent(ev) {
    var kind = String(ev.event || "")
    if (kind === "tick") {
      if (ev.level) root.level = String(ev.level)
      if (ev.snapshot) root.snapshot = ev.snapshot
      root.stateUpdated()
      if (root.cliAvailable && (ev.didScanDirectories === true || root.panelOpen)) {
        root.refreshStatus()
        if (root.panelOpen) root.refreshHistory()
      }
    } else if (kind === "alert" || kind === "spike") {
      if (root.cliAvailable) {
        root.refreshStatus()
        if (root.panelOpen) root.refreshHistory()
      }
    } else if (kind === "config_reloaded") {
      if (root.cliAvailable) {
        root.refreshConfig()
        root.refreshStatus()
        if (root.panelOpen) root.refreshCleanups()
      }
    }
  }

  // --- CLI discovery ---

  Process {
    id: probeProc
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var found = String(text || "").trim()
        root.cliChecked = true
        if (found.length > 0) {
          root.cliPath = found
          root.cliAvailable = true
          root.cliError = ""
          root.refreshAll()
        } else {
          root.cliPath = ""
          root.cliAvailable = false
          root.cliError = "diskhound CLI not found"
        }
      }
    }
    stderr: StdioCollector { waitForEnd: true }
  }

  function checkCli() {
    if (probeProc.running) return
    var custom = String(root.customCliPath || "").trim()
    var devRelease = root.pluginDir + "/../../cli/target/release/diskhound"
    var devDebug = root.pluginDir + "/../../cli/target/debug/diskhound"
    var script = [
      'for cand in "$1" "$(command -v diskhound 2>/dev/null || true)" "$HOME/.local/bin/diskhound" "$HOME/.cargo/bin/diskhound" "$2" "$3"; do',
      '  if [ -n "$cand" ] && [ -x "$cand" ]; then',
      '    printf "%s" "$cand"',
      '    exit 0',
      '  fi',
      'done',
      'exit 1'
    ].join("\n")
    probeProc.command = ["sh", "-c", script, "diskhound-probe", custom, devRelease, devDebug]
    probeProc.running = true
  }

  // --- One-shot CLI runner ---

  Component {
    id: oneshotComponent
    Process {
      id: proc
      property var callback: null
      property string outText: ""
      property string errText: ""
      stdout: StdioCollector {
        waitForEnd: true
        onStreamFinished: proc.outText = String(text || "")
      }
      stderr: StdioCollector {
        waitForEnd: true
        onStreamFinished: proc.errText = String(text || "")
      }
      onExited: function(exitCode) {
        var cb = proc.callback
        var out = proc.outText.trim()
        var err = proc.errText.trim()
        proc.destroy()
        if (!cb) return

        var parsed = null
        if (out.length > 0) {
          try { parsed = JSON.parse(out) } catch (e) {}
        }
        if (exitCode === 0) {
          cb(null, parsed, out)
        } else {
          cb({ exitCode: exitCode, message: err || out || ("Command failed (exit " + exitCode + ")") }, parsed, out)
        }
      }
    }
  }

  function runCli(args, callback) {
    if (!root.cliAvailable || !root.cliPath) {
      if (callback) callback({ exitCode: -1, message: root.cliError || "diskhound CLI not found" }, null, "")
      return
    }
    var p = oneshotComponent.createObject(root, {
      command: [root.cliPath].concat(args),
      callback: callback || null
    })
    if (p) p.running = true
  }

  // --- Data refresh operations ---

  function refreshAll() {
    refreshConfig()
    refreshStatus()
    refreshDaemonStatus()
    refreshHistory()
    refreshCleanups()
  }

  function refreshPanel() {
    refreshStatus()
    refreshDaemonStatus()
    refreshHistory()
    refreshCleanups()
  }

  function refreshConfig() {
    runCli(["config", "--json"], function(err, data) {
      if (err || !data || !data.config) return
      var dirs = Array.isArray(data.config.watchedDirectories) ? data.config.watchedDirectories : []
      var map = {}
      for (var i = 0; i < dirs.length; i++) {
        var d = dirs[i]
        if (d && d.path && d.warnMB !== undefined && d.warnMB !== null) {
          map[String(d.path)] = Number(d.warnMB)
        }
      }
      root.dirWarnMap = map
    })
  }

  function refreshStatus() {
    runCli(["status", "--json"], function(err, data) {
      if (err) {
        root.lastError = err.message
        return
      }
      if (!data || typeof data !== "object") return
      root.lastError = ""
      if (data.level) root.level = String(data.level)
      if (data.snapshot) root.snapshot = data.snapshot
      if (typeof data.warningGB === "number") root.warningGB = data.warningGB
      if (typeof data.criticalGB === "number") root.criticalGB = data.criticalGB
      if (Array.isArray(data.watchedDirectories)) {
        root.watchedDirectories = data.watchedDirectories
      }
      root.stateUpdated()
    })
  }

  function refreshHistory() {
    runCli(["history", "--hours", "24", "--json"], function(err, data) {
      if (!err && Array.isArray(data)) {
        root.historySamples = data
      }
    })
  }

  function refreshCleanups() {
    root.loadingCleanups = true
    runCli(["clean", "--json"], function(err, data) {
      root.loadingCleanups = false
      if (!err && Array.isArray(data)) {
        root.cleanupRecipes = data
      }
    })
  }

  function refreshDaemonStatus() {
    runCli(["daemon", "status", "--json"], function(err, data) {
      if (!err && data && typeof data === "object") {
        root.daemonStatus = data
        if (data.running === true && data.socketResponsive === true) {
          root.daemonConnected = true
        }
      }
    })
  }

  function triggerScan() {
    if (root.scanning || !root.cliAvailable) return
    root.scanning = true
    root.lastError = ""
    runCli(["scan", "--json"], function(err, data) {
      root.scanning = false
      if (err) {
        root.lastError = err.message
        return
      }
      if (data && typeof data === "object") {
        if (data.level) root.level = String(data.level)
        if (data.snapshot) root.snapshot = data.snapshot
      }
      root.refreshStatus()
      root.refreshHistory()
      root.refreshCleanups()
    })
  }

  function runCleanup(recipeId) {
    var id = String(recipeId || "")
    if (!id || root.runningRecipeId !== "" || !root.cliAvailable) return
    root.runningRecipeId = id
    runCli(["clean", "--run", id, "--json"], function(err, data) {
      root.runningRecipeId = ""
      var next = Object.assign({}, root.recipeFeedback)
      if (err || !data || !data.result) {
        next[id] = {
          ok: false,
          exitCode: err ? err.exitCode : -1,
          duration: 0,
          message: err ? err.message : "Cleanup failed"
        }
      } else {
        var r = data.result
        next[id] = {
          ok: Number(r.exitCode) === 0,
          exitCode: Number(r.exitCode),
          duration: Number(r.durationSeconds || 0),
          message: String(r.stderr || r.stdout || "").trim()
        }
      }
      root.recipeFeedback = next
      root.refreshStatus()
      root.refreshCleanups()
    })
  }
}
