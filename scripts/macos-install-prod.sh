#!/usr/bin/env bash
# Download the latest signed production Diskhound.app from GitHub Releases and install to /Applications/Diskhound.app.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/scripts/lib/ui.sh"

REPO="${DISKHOUND_RELEASE_REPO:-yuler/diskhound}"
INSTALL_APP_DIR="${DISKHOUND_APP_DIR:-/Applications}"
APP_NAME="Diskhound.app"
APP_BUNDLE="${INSTALL_APP_DIR}/${APP_NAME}"
TAG=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      TAG="${2:?missing value for --version}"
      shift 2
      ;;
    -h|--help)
      cat <<'EOF'
Usage: scripts/macos-install-prod.sh [--version <tag>]

Downloads the signed production Diskhound.app from GitHub Releases and installs
it to /Applications/Diskhound.app.
EOF
      exit 0
      ;;
    *)
      ui_err "Unknown argument: $1"
      exit 1
      ;;
  esac
done

resolve_tag() {
  if [[ -n "$TAG" ]]; then
    [[ "$TAG" == v* ]] && printf '%s\n' "$TAG" || printf 'v%s\n' "$TAG"
    return
  fi
  if command -v gh >/dev/null 2>&1; then
    gh release view -R "$REPO" --json tagName --jq '.tagName'
  else
    curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest" \
      | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])'
  fi
}

ui_step "Resolving production release from ${REPO}..."
RELEASE_TAG="$(resolve_tag)"
if [[ -z "$RELEASE_TAG" ]]; then
  ui_err "No published release found for ${REPO}."
  exit 1
fi
VERSION="${RELEASE_TAG#v}"
ARCHIVE_NAME="Diskhound-${VERSION}.zip"

TMP_DIR="$(mktemp -d)"
STAGE_DIR=""
cleanup() {
  if [[ -n "$STAGE_DIR" && -d "$STAGE_DIR/previous.app" && ! -e "$APP_BUNDLE" ]]; then
    mv "$STAGE_DIR/previous.app" "$APP_BUNDLE" || true
  fi
  [[ -n "$STAGE_DIR" ]] && rm -rf "$STAGE_DIR"
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

download_asset() {
  local pattern="$1"
  local dest="$2"
  if command -v gh >/dev/null 2>&1; then
    gh release download "$RELEASE_TAG" -R "$REPO" -p "$pattern" -D "$dest" --clobber
  else
    curl -fsSL -o "${dest}/${pattern}" \
      "https://github.com/${REPO}/releases/download/${RELEASE_TAG}/${pattern}"
  fi
}

ui_spin "Downloading ${ARCHIVE_NAME} (${RELEASE_TAG})..." download_asset "$ARCHIVE_NAME" "$TMP_DIR"

if ! download_asset "SHA256SUMS" "$TMP_DIR"; then
  ui_err "Could not download SHA256SUMS for ${RELEASE_TAG}; refusing to install an unverified app."
  exit 1
fi
expected="$(awk -v name="$ARCHIVE_NAME" '$2 == name || $2 == "./" name { print $1; exit }' "$TMP_DIR/SHA256SUMS")"
if [[ -z "$expected" ]]; then
  ui_err "SHA256SUMS for ${RELEASE_TAG} has no entry for ${ARCHIVE_NAME}; refusing to install an unverified app."
  exit 1
fi
ui_step "Verifying SHA-256 checksum..."
actual="$(shasum -a 256 "$TMP_DIR/$ARCHIVE_NAME" | awk '{print $1}')"
if [[ "$actual" != "$expected" ]]; then
  ui_err "Checksum mismatch for ${ARCHIVE_NAME} (expected ${expected}, got ${actual})"
  exit 1
fi

mkdir -p "$INSTALL_APP_DIR"
STAGE_DIR="$(mktemp -d "$INSTALL_APP_DIR/.diskhound-prod.XXXXXX")"
ui_step "Extracting ${ARCHIVE_NAME}..."
ditto -x -k "$TMP_DIR/$ARCHIVE_NAME" "$STAGE_DIR"

if [[ ! -d "$STAGE_DIR/$APP_NAME" ]]; then
  ui_err "Expected ${APP_NAME} inside ${ARCHIVE_NAME}"
  exit 1
fi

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
  mv "$APP_BUNDLE" "$STAGE_DIR/previous.app"
fi
mv "$STAGE_DIR/$APP_NAME" "$APP_BUNDLE"

ui_step "Launching ${APP_BUNDLE}..."
open "${APP_BUNDLE}"
ui_ok "Installed production ${APP_NAME} ${RELEASE_TAG} to ${APP_BUNDLE}"
