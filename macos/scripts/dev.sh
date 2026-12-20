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
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"
cp -f "${APP_BIN}" "${APP_BUNDLE}/Contents/MacOS/DiskhoundApp"
cp -f "${CLI_BIN}" "${APP_BUNDLE}/Contents/MacOS/diskhound"
chmod +x "${APP_BUNDLE}/Contents/MacOS/DiskhoundApp" "${APP_BUNDLE}/Contents/MacOS/diskhound"
if [[ -d "${MACOS_DIR}/Resources" ]]; then
  cp -f "${MACOS_DIR}/Resources/"* "${APP_BUNDLE}/Contents/Resources/" 2>/dev/null || true
fi

cat > "${APP_BUNDLE}/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>DiskhoundApp</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>dev.yuler.diskhound.dev</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Diskhound (Dev)</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0-dev</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <false/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

if pgrep -f "${APP_BUNDLE}/Contents/MacOS/DiskhoundApp" >/dev/null 2>&1; then
  log_step "Stopping running dev instance..."
  pkill -f "${APP_BUNDLE}/Contents/MacOS/DiskhoundApp" || true
  sleep 0.3
fi

log_step "Launching ${APP_BUNDLE}..."
open "${APP_BUNDLE}"
