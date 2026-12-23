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

mkdir -p "$INSTALL_APP_DIR"
stage="$(mktemp -d "$INSTALL_APP_DIR/.diskhound.XXXXXX")"
cleanup_stage() {
  if [[ -d "$stage/previous.app" && ! -e "$APP_BUNDLE" ]]; then
    mv "$stage/previous.app" "$APP_BUNDLE" || return 1
  fi
  rm -rf "$stage"
}
trap cleanup_stage EXIT
log_step "Assembling and signing Diskhound..."
bash "$MACOS_DIR/scripts/bundle.sh" "$BUILD_DIR" "$stage/$APP_NAME"
sign_env="${DISKHOUND_SIGN_ENV:-}"
if [[ -z "$sign_env" && -f "$MACOS_DIR/../.env" ]]; then
  sign_env="$MACOS_DIR/../.env"
fi
bash "$MACOS_DIR/scripts/sign-local.sh" "$stage/$APP_NAME" "$APP_BUNDLE" "$sign_env"

running_pids() {
  ps -U "$USER" -o pid=,comm= | awk -v app="$APP_BUNDLE/Contents/MacOS/DiskhoundApp" '
    { pid = $1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, ""); if ($0 == app) print pid }
  '
}
pids="$(running_pids)"
if [[ -n "$pids" ]]; then
  log_step "Stopping running Diskhound..."
  while read -r pid; do kill -TERM "$pid" 2>/dev/null || true; done <<< "$pids"
  for ((i=0; i<100; i++)); do
    [[ -n "$(running_pids)" ]] || break
    sleep 0.1
  done
  if [[ -n "$(running_pids)" ]]; then
    echo "Diskhound is still running. Installation cancelled." >&2
    exit 1
  fi
fi

if [[ -d "$APP_BUNDLE" ]]; then
  mv "$APP_BUNDLE" "$stage/previous.app"
fi
mv "$stage/$APP_NAME" "$APP_BUNDLE"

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
