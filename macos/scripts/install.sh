#!/usr/bin/env bash
set -euo pipefail

MACOS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Diskhound.app"
INSTALL_APP_DIR="${DISKHOUND_APP_DIR:-/Applications}"
APP_BUNDLE="${INSTALL_APP_DIR}/${APP_NAME}"
BIN_LINK_DIR="${DISKHOUND_BIN_DIR:-${HOME}/.local/bin}"

log_step() {
  if command -v gum >/dev/null 2>&1; then
    gum style --foreground 212 --bold "==> $*"
  else
    echo "==> $*"
  fi
}

run_step() {
  local title="$1"
  shift
  if command -v gum >/dev/null 2>&1 && [[ -t 1 ]]; then
    gum spin --spinner dot --title "${title}" -- "$@"
  else
    log_step "${title}"
    "$@"
  fi
}

cd "${MACOS_DIR}"
run_step "Building diskhound (release)..." swift build -c release

BUILD_DIR="$(swift build -c release --show-bin-path)"
APP_BIN="${BUILD_DIR}/DiskhoundApp"
CLI_BIN="${BUILD_DIR}/diskhound"

if [[ ! -x "${APP_BIN}" || ! -x "${CLI_BIN}" ]]; then
  echo "error: expected release binaries not found in ${BUILD_DIR}" >&2
  exit 1
fi

APP_PROCESS="${APP_BUNDLE}/Contents/MacOS/DiskhoundApp"
if pgrep -f "${APP_PROCESS}" >/dev/null 2>&1; then
  log_step "Stopping running Diskhound..."
  pkill -f "${APP_PROCESS}" || true
  sleep 0.3
fi

log_step "Assembling ${APP_BUNDLE}..."
bash "$MACOS_DIR/scripts/bundle.sh" "$BUILD_DIR" "$APP_BUNDLE"

log_step "Symlinking CLI to ${BIN_LINK_DIR}/diskhound..."
mkdir -p "${BIN_LINK_DIR}"
if [[ ! -e "$BIN_LINK_DIR/diskhound" && ! -L "$BIN_LINK_DIR/diskhound" ]]; then
  ln -s "$APP_BUNDLE/Contents/MacOS/diskhound" "$BIN_LINK_DIR/diskhound"
elif [[ "$(readlink "$BIN_LINK_DIR/diskhound" || true)" != "$APP_BUNDLE/Contents/MacOS/diskhound" ]]; then
  echo "Existing CLI left unchanged" >&2
fi

log_step "Launching ${APP_BUNDLE}..."
open "${APP_BUNDLE}"

if command -v gum >/dev/null 2>&1; then
  gum style --border rounded --padding "0 1" --border-foreground 42 \
    "Installed:" \
    "  App : ${APP_BUNDLE}" \
    "  CLI : ${BIN_LINK_DIR}/diskhound" \
    "" \
    "Next steps:" \
    "  diskhound status"
else
  echo ""
  echo "Installed:"
  echo "  App : ${APP_BUNDLE}"
  echo "  CLI : ${BIN_LINK_DIR}/diskhound"
  echo ""
  echo "Next steps:"
  echo "  diskhound status"
fi
