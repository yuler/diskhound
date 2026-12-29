#!/usr/bin/env bash
# Install, inspect, validate, or uninstall the Diskhound Omarchy Shell plugin
# and optional systemd --user daemon service.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/ui.sh
source "$ROOT_DIR/scripts/lib/ui.sh"

PLUGIN_ID="diskhound"
PLUGIN_SRC="$ROOT_DIR/plugins/omarchy"
PLUGIN_DEST="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins/$PLUGIN_ID"
SYSTEMD_SRC="$PLUGIN_SRC/systemd/diskhound.service"
SYSTEMD_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
SYSTEMD_DEST="$SYSTEMD_DIR/diskhound.service"

usage() {
  cat <<'EOF'
Usage: scripts/omarchy-install.sh <command> [options]

Commands:
  install [--no-systemd]     Symlink plugins/omarchy, enable widget, install & start systemd user daemon
  uninstall [--keep-systemd] Remove plugin symlink and stop/disable systemd user daemon
  status                     Show plugin symlink, CLI binary, and systemd daemon status
  check                      Validate manifest.json, i18n JSON, daemon_bridge.py, and QML syntax
  reload [--restart]         Rescan Omarchy Shell plugins (or restart shell with --restart)
EOF
}

require_linux() {
  if [[ "$(uname -s)" != "Linux" ]]; then
    ui_err "Omarchy plugin install requires Linux."
    exit 1
  fi
}

reload_omarchy_shell() {
  local restart="${1:-false}"
  if [[ "$restart" == "true" ]]; then
    if command -v omarchy-restart-shell >/dev/null 2>&1; then
      ui_step "Restarting Omarchy Shell..."
      omarchy-restart-shell
      ui_ok "Omarchy Shell restarted"
    else
      ui_warn "omarchy-restart-shell not found on PATH."
    fi
    return 0
  fi

  if command -v omarchy-shell >/dev/null 2>&1; then
    ui_step "Rescanning Omarchy Shell plugins..."
    if omarchy-shell -q shell rescanPlugins >/dev/null 2>&1; then
      ui_ok "Omarchy Shell rescanned plugins"
    else
      ui_warn "Could not rescan Omarchy Shell (is it running?)"
    fi
  else
    ui_warn "omarchy-shell not found on PATH; skipping plugin rescan."
  fi
}

cmd_install() {
  require_linux
  local with_systemd=true
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --no-systemd) with_systemd=false; shift ;;
      -h|--help) usage; exit 0 ;;
      *) ui_err "Unknown option for install: $1"; exit 1 ;;
    esac
  done

  mkdir -p "$(dirname "$PLUGIN_DEST")"
  if [[ -e "$PLUGIN_DEST" && ! -L "$PLUGIN_DEST" ]]; then
    rm -rf "$PLUGIN_DEST"
  fi
  ln -sfn "$PLUGIN_SRC" "$PLUGIN_DEST"
  ui_ok "Linked $PLUGIN_DEST -> $PLUGIN_SRC"

  if command -v omarchy-plugin-enable >/dev/null 2>&1; then
    if omarchy-plugin-enable "$PLUGIN_ID" >/dev/null 2>&1; then
      ui_ok "Enabled '$PLUGIN_ID' in Omarchy bar"
    else
      ui_warn "Could not auto-enable '$PLUGIN_ID' (is Omarchy Shell running?)"
    fi
  else
    ui_warn "omarchy-plugin-enable not found; add {\"id\": \"$PLUGIN_ID\"} to ~/.config/omarchy/shell.json"
  fi

  if [[ "$with_systemd" == "true" ]]; then
    if command -v systemctl >/dev/null 2>&1; then
      mkdir -p "$SYSTEMD_DIR"
      install -m 644 "$SYSTEMD_SRC" "$SYSTEMD_DEST"
      systemctl --user daemon-reload
      systemctl --user enable --now diskhound.service
      ui_ok "Installed and started systemd user service ($SYSTEMD_DEST)"
    else
      ui_warn "systemctl not found; skipping systemd user service installation."
    fi
  fi

  reload_omarchy_shell false
}

cmd_uninstall() {
  require_linux
  local keep_systemd=false
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --keep-systemd) keep_systemd=true; shift ;;
      -h|--help) usage; exit 0 ;;
      *) ui_err "Unknown option for uninstall: $1"; exit 1 ;;
    esac
  done

  if [[ -L "$PLUGIN_DEST" || -e "$PLUGIN_DEST" ]]; then
    rm -rf "$PLUGIN_DEST"
    ui_ok "Removed $PLUGIN_DEST"
  else
    ui_warn "Plugin not installed at $PLUGIN_DEST"
  fi

  if [[ "$keep_systemd" == "false" ]]; then
    if command -v systemctl >/dev/null 2>&1; then
      systemctl --user disable --now diskhound.service >/dev/null 2>&1 || true
    fi
    if [[ -f "$SYSTEMD_DEST" || -L "$SYSTEMD_DEST" ]]; then
      rm -f "$SYSTEMD_DEST"
      command -v systemctl >/dev/null 2>&1 && systemctl --user daemon-reload || true
      ui_ok "Removed $SYSTEMD_DEST"
    fi
  fi

  reload_omarchy_shell false
}

cmd_status() {
  local plugin_state="not installed"
  if [[ -L "$PLUGIN_DEST" ]]; then
    plugin_state="linked -> $(readlink "$PLUGIN_DEST")"
  elif [[ -d "$PLUGIN_DEST" ]]; then
    plugin_state="installed (directory)"
  fi

  local cli_state="not found"
  local cli_bin
  cli_bin="$(command -v diskhound 2>/dev/null || true)"
  if [[ -z "$cli_bin" && -x "$HOME/.local/bin/diskhound" ]]; then
    cli_bin="$HOME/.local/bin/diskhound"
  fi
  if [[ -n "$cli_bin" ]]; then
    cli_state="$cli_bin"
  fi

  local systemd_state="not installed"
  if [[ -f "$SYSTEMD_DEST" || -L "$SYSTEMD_DEST" ]]; then
    if command -v systemctl >/dev/null 2>&1; then
      local active enabled
      active="$(systemctl --user is-active diskhound.service 2>/dev/null || echo inactive)"
      enabled="$(systemctl --user is-enabled diskhound.service 2>/dev/null || echo disabled)"
      systemd_state="${active} (${enabled})"
    else
      systemd_state="unit file present"
    fi
  fi

  printf '  plugin  : %s\n' "$plugin_state"
  printf '  cli     : %s\n' "$cli_state"
  printf '  systemd : %s\n' "$systemd_state"
}

cmd_reload() {
  require_linux
  local restart=false
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --restart) restart=true; shift ;;
      -h|--help) usage; exit 0 ;;
      *) ui_err "Unknown option for reload: $1"; exit 1 ;;
    esac
  done
  reload_omarchy_shell "$restart"
}

cmd_check() {
  local failed=false

  ui_step "Checking manifest.json and i18n JSON syntax..."
  if python3 - "$PLUGIN_SRC" <<'PY'
import glob, json, os, sys
root = sys.argv[1]
files = [os.path.join(root, "manifest.json")] + sorted(glob.glob(os.path.join(root, "i18n", "*.json")))
for path in files:
    with open(path, "r", encoding="utf-8") as f:
        json.load(f)
PY
  then
    ui_ok "JSON files valid"
  else
    ui_err "Invalid JSON in plugins/omarchy"
    failed=true
  fi

  ui_step "Checking daemon_bridge.py syntax..."
  if python3 - "$PLUGIN_SRC/daemon_bridge.py" <<'PY'
import ast, pathlib, sys
path = pathlib.Path(sys.argv[1])
ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
PY
  then
    ui_ok "daemon_bridge.py syntax valid"
  else
    ui_err "daemon_bridge.py has syntax errors"
    failed=true
  fi

  if command -v omarchy-plugin-validate >/dev/null 2>&1; then
    ui_step "Running omarchy-plugin-validate..."
    if omarchy-plugin-validate "$PLUGIN_SRC"; then
      ui_ok "omarchy-plugin-validate passed"
    else
      ui_err "omarchy-plugin-validate failed"
      failed=true
    fi
  else
    ui_warn "omarchy-plugin-validate not installed; skipping manifest schema check"
  fi

  if command -v qmllint >/dev/null 2>&1; then
    ui_step "Running qmllint on QML files..."
    if qmllint "$PLUGIN_SRC"/*.qml; then
      ui_ok "qmllint passed"
    else
      ui_err "qmllint failed"
      failed=true
    fi
  else
    ui_warn "qmllint not installed; skipping QML lint"
  fi

  if [[ "$failed" == "true" ]]; then
    exit 1
  fi
}

cmd="${1:-install}"
if [[ $# -gt 0 ]]; then
  shift
fi

case "$cmd" in
  install) cmd_install "$@" ;;
  uninstall) cmd_uninstall "$@" ;;
  status) cmd_status "$@" ;;
  check) cmd_check "$@" ;;
  reload) cmd_reload "$@" ;;
  -h|--help) usage ;;
  *)
    ui_err "Unknown command: $cmd"
    usage >&2
    exit 1
    ;;
esac
