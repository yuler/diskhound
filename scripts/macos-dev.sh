#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/scripts/lib/ui.sh"

MACOS_DIR="${ROOT_DIR}/macos"
APP_NAME="Diskhound Dev.app"
APP_BUNDLE="${MACOS_DIR}/.build/${APP_NAME}"

cd "${MACOS_DIR}"
ui_spin "Building diskhound (debug)..." swift build

BUILD_DIR="$(swift build --show-bin-path)"
APP_BIN="${BUILD_DIR}/DiskhoundApp"
CLI_BIN="${BUILD_DIR}/diskhound"

if [[ ! -x "${APP_BIN}" || ! -x "${CLI_BIN}" ]]; then
  ui_err "Expected debug binaries not found in ${BUILD_DIR}"
  exit 1
fi

ui_step "Assembling dev bundle ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
bash "${ROOT_DIR}/scripts/macos-bundle.sh" "${BUILD_DIR}" "${APP_BUNDLE}" dev

if pgrep -f "${APP_BUNDLE}/Contents/MacOS/DiskhoundApp" >/dev/null 2>&1; then
  ui_step "Stopping running dev instance..."
  pkill -f "${APP_BUNDLE}/Contents/MacOS/DiskhoundApp" || true
  sleep 0.3
fi

ui_step "Launching ${APP_BUNDLE}..."
open "${APP_BUNDLE}"
ui_ok "Launched ${APP_BUNDLE} (dev.yuler.diskhound.dev)"
