import QtQuick
import Quickshell
import Quickshell.Io
import "Helpers.js" as Helpers

// Manages diskhound CLI discovery, --json commands, config/recipe persistence,
// remote E2EE actions, and live daemon.sock streaming via daemon_bridge.py.
Item {
  id: root

  property string pluginDir: ""
  property string customCliPath: ""
  property bool panelOpen: false

  // Local UI preferences (persisted in ~/.config/diskhound/omarchy-ui.json)
  property bool showSpaceInBar: true
  property string unitMode: "decimal" // "decimal" (GB) | "binary" (GiB)

  // CLI discovery
  property string cliPath: ""
  property bool cliAvailable: false
  property bool cliChecked: false
  property string cliError: ""

  // Daemon state
  property bool daemonConnected: false
  property var daemonStatus: null

  // Config & paths
  property var config: null
  property var configPaths: ({})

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

  // Remote E2EE state
  property var remoteStatus: null
  property var remoteDevices: []
  property string remotePairingUri: ""
  property var remoteQrMatrix: []
  property string remoteMessage: ""
  property bool remoteBusy: false

  // Action states
  property bool scanning: false
  property bool loadingCleanups: false
  property bool savingConfig: false
  property string runningRecipeId: ""
  property var recipeFeedback: ({})
  property string lastError: ""

  signal stateUpdated()

  Component.onCompleted: {
    loadUiPrefs()
    checkCli()
  }

  onCustomCliPathChanged: {
    if (cliChecked) checkCli()
  }

  onPanelOpenChanged: {
    if (panelOpen && cliAvailable) {
      refreshPanel()
    }
  }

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

  // --- Generic one-shot Process runner ---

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

  function runCommand(cmdArray, callback) {
    var p = oneshotComponent.createObject(root, {
      command: cmdArray,
      callback: callback || null
    })
    if (p) p.running = true
  }

  function runCli(args, callback) {
    if (!root.cliAvailable || !root.cliPath) {
      if (callback) callback({ exitCode: -1, message: root.cliError || "diskhound CLI not found" }, null, "")
      return
    }
    runCommand([root.cliPath].concat(args), callback)
  }

  function runCliWithStdin(args, stdinText, callback) {
    if (!root.cliAvailable || !root.cliPath) {
      if (callback) callback({ exitCode: -1, message: root.cliError || "diskhound CLI not found" }, null, "")
      return
    }
    var script = 'bin="$1"; payload="$2"; shift 2; printf "%s" "$payload" | "$bin" "$@"'
    runCommand(["sh", "-c", script, "dh-stdin", root.cliPath, String(stdinText || "")].concat(args), callback)
  }

  // --- UI preferences (~/.config/diskhound/omarchy-ui.json) ---

  function loadUiPrefs() {
    runCommand(["sh", "-c", 'cat "${XDG_CONFIG_HOME:-$HOME/.config}/diskhound/omarchy-ui.json" 2>/dev/null || echo "{}"'], function(err, data) {
      if (err || !data || typeof data !== "object") return
      if (typeof data.showSpaceInBar === "boolean") root.showSpaceInBar = data.showSpaceInBar
      if (data.unitMode === "binary" || data.unitMode === "decimal") root.unitMode = data.unitMode
    })
  }

  function saveUiPrefs(nextShowSpace, nextUnitMode) {
    root.showSpaceInBar = Boolean(nextShowSpace)
    root.unitMode = nextUnitMode === "binary" ? "binary" : "decimal"
    var payload = JSON.stringify({ showSpaceInBar: root.showSpaceInBar, unitMode: root.unitMode })
    var script = 'dir="${XDG_CONFIG_HOME:-$HOME/.config}/diskhound"; mkdir -p "$dir"; printf "%s" "$1" > "$dir/omarchy-ui.json"'
    runCommand(["sh", "-c", script, "dh-prefs", payload], null)
  }

  // --- CLI discovery ---

  function checkCli() {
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
    runCommand(["sh", "-c", script, "diskhound-probe", custom, devRelease, devDebug], function(err, _parsed, out) {
      root.cliChecked = true
      var found = String(out || "").trim()
      if (!err && found.length > 0) {
        root.cliPath = found
        root.cliAvailable = true
        root.cliError = ""
        root.refreshAll()
      } else {
        root.cliPath = ""
        root.cliAvailable = false
        root.cliError = "diskhound CLI not found"
      }
    })
  }

  // --- Data refresh ---

  function refreshAll() {
    refreshConfig()
    refreshStatus()
    refreshDaemonStatus()
    refreshHistory()
    refreshCleanups()
  }

  function refreshPanel() {
    refreshConfig()
    refreshStatus()
    refreshDaemonStatus()
    refreshHistory()
    refreshCleanups()
  }

  function refreshConfig() {
    runCli(["config", "--json"], function(err, data) {
      if (err || !data) return
      if (data.paths && typeof data.paths === "object") {
        root.configPaths = data.paths
      }
      if (!data.config) return
      root.config = data.config
      if (typeof data.config.warningGB === "number") root.warningGB = data.config.warningGB
      if (typeof data.config.criticalGB === "number") root.criticalGB = data.config.criticalGB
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

  function saveConfig(nextConfig, callback) {
    if (!nextConfig || !root.cliAvailable) return
    root.savingConfig = true
    var jsonStr = JSON.stringify(nextConfig)
    runCliWithStdin(["config", "--set-json"], jsonStr, function(err) {
      root.savingConfig = false
      if (err) {
        root.lastError = err.message
      } else {
        root.lastError = ""
        root.config = nextConfig
        root.refreshConfig()
        root.refreshStatus()
      }
      if (callback) callback(err)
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
      if (!err && Array.isArray(data)) root.historySamples = data
    })
  }

  function refreshCleanups() {
    root.loadingCleanups = true
    runCli(["clean", "--estimate", "--json"], function(err, data) {
      root.loadingCleanups = false
      if (!err && Array.isArray(data)) root.cleanupRecipes = data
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

  function restartDaemon() {
    runCommand(["systemctl", "--user", "restart", "diskhound.service"], function() {
      root.refreshDaemonStatus()
      root.refreshStatus()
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

  // --- Cleanups execution & persistence ---

  function runCleanup(recipe) {
    if (!recipe || !recipe.id || root.runningRecipeId !== "" || !root.cliAvailable) return
    var id = String(recipe.id)
    var cmd = String(recipe.command || "")

    // Sudo recipes need a TTY for password prompt: launch in Omarchy terminal window.
    if (Helpers.requiresSudo(cmd)) {
      var runner = 'printf "Running: %s\\n\\n" "$1"; sh -c "$1"; ec=$?; printf "\\n--- Exit code: %d (press Enter to close) ---" "$ec"; read -r _'
      var launch = [
        'if command -v xdg-terminal-exec >/dev/null 2>&1; then',
        '  xdg-terminal-exec sh -c "$1" _ "$2"',
        'elif command -v ghostty >/dev/null 2>&1; then',
        '  ghostty -e sh -c "$1" _ "$2"',
        'elif command -v alacritty >/dev/null 2>&1; then',
        '  alacritty -e sh -c "$1" _ "$2"',
        'elif command -v kitty >/dev/null 2>&1; then',
        '  kitty sh -c "$1" _ "$2"',
        'else',
        '  exit 127',
        'fi'
      ].join("\n")
      runCommand(["sh", "-c", launch, "dh-term", runner, cmd], function(err) {
        var next = Object.assign({}, root.recipeFeedback)
        next[id] = {
          ok: !err,
          exitCode: err ? err.exitCode : 0,
          duration: 0,
          terminal: true,
          message: err ? err.message : ""
        }
        root.recipeFeedback = next
        root.refreshStatus()
        root.refreshCleanups()
      })
      return
    }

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

  function saveRecipes(recipesArray, callback) {
    if (!Array.isArray(recipesArray) || !root.cliAvailable) return
    runCliWithStdin(["clean", "--save-json"], JSON.stringify(recipesArray), function(err) {
      if (err) {
        root.lastError = err.message
      } else {
        root.lastError = ""
        root.refreshCleanups()
      }
      if (callback) callback(err)
    })
  }

  // --- OS helpers ---

  function openPath(path) {
    if (!path) return
    runCommand(["xdg-open", String(path)], null)
  }

  function copyToClipboard(text) {
    if (!text) return
    var script = 'if command -v wl-copy >/dev/null 2>&1; then printf "%s" "$1" | wl-copy; elif command -v xclip >/dev/null 2>&1; then printf "%s" "$1" | xclip -selection clipboard; fi'
    runCommand(["sh", "-c", script, "dh-copy", String(text)], null)
  }

  // --- Remote E2EE sync ---

  function refreshRemote() {
    if (!root.cliAvailable) return
    root.remoteBusy = true
    runCli(["remote", "status", "--json"], function(err, data) {
      root.remoteBusy = false
      if (!err && data && typeof data === "object") {
        root.remoteStatus = data
        if (data.paired === true) {
          root.refreshRemoteDevices()
        } else {
          root.remoteDevices = []
        }
      }
    })
  }

  function refreshRemoteDevices() {
    runCli(["remote", "devices", "--json"], function(err, data) {
      if (!err && Array.isArray(data)) {
        root.remoteDevices = data
      } else if (!err && data && Array.isArray(data.devices)) {
        root.remoteDevices = data.devices
      }
    })
  }

  function _renderQrForUri(uri) {
    root.remotePairingUri = String(uri || "")
    root.remoteQrMatrix = []
    if (!root.remotePairingUri) return
    runCommand(["python3", root.pluginDir + "/qr_helper.py", root.remotePairingUri], function(err, data) {
      if (!err && data && data.ok === true && Array.isArray(data.rows)) {
        root.remoteQrMatrix = data.rows
      }
    })
  }

  function createRemoteVault(relayUrl) {
    if (root.remoteBusy || !root.cliAvailable) return
    root.remoteBusy = true
    root.remoteMessage = ""
    var args = ["pair", "--init", "--json"]
    if (relayUrl) args = ["pair", "--init", "--relay", String(relayUrl), "--json"]
    runCli(args, function(err, data) {
      root.remoteBusy = false
      if (err) {
        root.remoteMessage = err.message
        return
      }
      // The CLI serializes this field as `pairingURI`.
      var createdUri = data ? (data.pairingURI || data.pairingUri || data.uri || "") : ""
      if (createdUri) root._renderQrForUri(createdUri)
      else root.remoteMessage = "Pairing URI missing from CLI response"
      root.refreshConfig()
      root.refreshRemote()
    })
  }

  function joinRemoteVault(uri) {
    var trimmed = String(uri || "").trim()
    if (!trimmed || root.remoteBusy || !root.cliAvailable) return
    root.remoteBusy = true
    root.remoteMessage = ""
    // `pair` takes the pairing URI as a positional argument (no --uri flag).
    runCli(["pair", "--json", "--", trimmed], function(err) {
      root.remoteBusy = false
      if (err) {
        root.remoteMessage = err.message
        return
      }
      root.remotePairingUri = ""
      root.remoteQrMatrix = []
      root.refreshConfig()
      root.refreshRemote()
    })
  }

  function mintRemotePairingUri() {
    if (root.remoteBusy || !root.cliAvailable) return
    root.remoteBusy = true
    root.remoteMessage = ""
    runCli(["remote", "pair-uri", "--json"], function(err, data) {
      root.remoteBusy = false
      if (err) {
        root.remoteMessage = err.message
        return
      }
      // The CLI serializes this field as `pairingURI`.
      var uri = data ? (data.pairingURI || data.pairingUri || data.uri || "") : ""
      if (uri) root._renderQrForUri(uri)
      else root.remoteMessage = "Pairing URI missing from CLI response"
    })
  }

  function syncRemoteNow() {
    if (root.remoteBusy || !root.cliAvailable) return
    root.remoteBusy = true
    root.remoteMessage = ""
    runCli(["remote", "sync", "--json"], function(err) {
      root.remoteBusy = false
      root.remoteMessage = err ? err.message : "Synced"
      root.refreshRemote()
    })
  }

  function revokeRemoteDevice(deviceId) {
    if (!deviceId || root.remoteBusy || !root.cliAvailable) return
    root.remoteBusy = true
    runCli(["remote", "revoke", String(deviceId), "--json"], function(err) {
      root.remoteBusy = false
      if (err) root.remoteMessage = err.message
      root.refreshRemoteDevices()
    })
  }

  function unpairRemoteVault() {
    if (root.remoteBusy || !root.cliAvailable) return
    root.remoteBusy = true
    root.remoteMessage = ""
    runCli(["remote", "unpair", "--json"], function(err) {
      root.remoteBusy = false
      if (err) root.remoteMessage = err.message
      root.remotePairingUri = ""
      root.remoteQrMatrix = []
      root.refreshConfig()
      root.refreshRemote()
    })
  }
}
