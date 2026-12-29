#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/scripts/lib/ui.sh"

MACOS_DIR="${ROOT_DIR}/macos"
APP_NAME="Diskhound Dev.app"
INSTALL_APP_DIR="${DISKHOUND_APP_DIR:-/Applications}"
APP_BUNDLE="${INSTALL_APP_DIR}/${APP_NAME}"

cd "${ROOT_DIR}/cli"
ui_spin "Building Rust diskhound CLI (release)..." cargo build --release
CLI_BIN="${ROOT_DIR}/cli/target/release/diskhound"

cd "${MACOS_DIR}"
ui_spin "Building DiskhoundApp (release)..." swift build -c release

BUILD_DIR="$(swift build -c release --show-bin-path)"
APP_BIN="${BUILD_DIR}/DiskhoundApp"

if [[ ! -x "${APP_BIN}" || ! -x "${CLI_BIN}" ]]; then
  ui_err "Expected release binaries not found (app: ${APP_BIN}, cli: ${CLI_BIN})"
  exit 1
fi

mkdir -p "$INSTALL_APP_DIR"
stage="$(mktemp -d "$INSTALL_APP_DIR/.diskhound-dev.XXXXXX")"
cleanup_stage() {
  if [[ -d "$stage/previous.app" && ! -e "$APP_BUNDLE" ]]; then
    mv "$stage/previous.app" "$APP_BUNDLE" || return 1
  fi
  rm -rf "$stage"
}
trap cleanup_stage EXIT

ui_step "Assembling and signing ${APP_NAME}..."
bash "${ROOT_DIR}/scripts/macos-bundle.sh" "$BUILD_DIR" "$stage/$APP_NAME" dev "$CLI_BIN"
sign_env="${DISKHOUND_SIGN_ENV:-}"
if [[ -z "$sign_env" && -f "${ROOT_DIR}/.env" ]]; then
  sign_env="${ROOT_DIR}/.env"
fi
bash "${ROOT_DIR}/scripts/macos-sign-local.sh" "$stage/$APP_NAME" "$APP_BUNDLE" "$sign_env"

running_pids() {
  ps -U "$USER" -o pid=,comm= | awk -v app="$APP_BUNDLE/Contents/MacOS/DiskhoundApp" '
    { pid = $1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, ""); if ($0 == app) print pid }
  '
}
pids="$(running_pids)"
if [[ -n "$pids" ]]; then
  ui_step "Stopping running ${APP_NAME}..."
  while read -r pid; do kill -TERM "$pid" 2>/dev/null || true; done <<< "$pids"
  for ((i=0; i<100; i++)); do
    [[ -n "$(running_pids)" ]] || break
    sleep 0.1
  done
  if [[ -n "$(running_pids)" ]]; then
    ui_err "${APP_NAME} is still running. Installation cancelled."
    exit 1
  fi
fi

if [[ -d "$APP_BUNDLE" ]]; then
  mv "$APP_BUNDLE" "$stage/previous.app"
fi
mv "$stage/$APP_NAME" "$APP_BUNDLE"

ui_step "Launching ${APP_BUNDLE}..."
open "${APP_BUNDLE}"
ui_ok "Installed ${APP_BUNDLE} (dev.yuler.diskhound.dev, data: ~/Library/Application Support/diskhound-dev)"
