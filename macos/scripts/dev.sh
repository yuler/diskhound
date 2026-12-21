#!/usr/bin/env bash
set -euo pipefail

MACOS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Diskhound.app"
APP_BUNDLE="${MACOS_DIR}/.build/${APP_NAME}"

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
run_step "Building diskhound (debug)..." swift build

BUILD_DIR="$(swift build --show-bin-path)"
APP_BIN="${BUILD_DIR}/DiskhoundApp"
CLI_BIN="${BUILD_DIR}/diskhound"

if [[ ! -x "${APP_BIN}" || ! -x "${CLI_BIN}" ]]; then
  echo "error: expected debug binaries not found in ${BUILD_DIR}" >&2
  exit 1
fi

log_step "Assembling dev bundle ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
bash "$MACOS_DIR/scripts/bundle.sh" "$BUILD_DIR" "$APP_BUNDLE" dev

if pgrep -f "${APP_BUNDLE}/Contents/MacOS/DiskhoundApp" >/dev/null 2>&1; then
  log_step "Stopping running dev instance..."
  pkill -f "${APP_BUNDLE}/Contents/MacOS/DiskhoundApp" || true
  sleep 0.3
fi

log_step "Launching ${APP_BUNDLE}..."
open "${APP_BUNDLE}"
