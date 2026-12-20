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

log_step "Assembling ${APP_BUNDLE}..."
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
    <string>dev.yuler.diskhound</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Diskhound</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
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

log_step "Symlinking CLI to ${BIN_LINK_DIR}/diskhound..."
mkdir -p "${BIN_LINK_DIR}"
ln -sf "${APP_BUNDLE}/Contents/MacOS/diskhound" "${BIN_LINK_DIR}/diskhound"

if command -v gum >/dev/null 2>&1; then
  gum style --border rounded --padding "0 1" --border-foreground 42 \
    "Installed:" \
    "  App : ${APP_BUNDLE}" \
    "  CLI : ${BIN_LINK_DIR}/diskhound" \
    "" \
    "Next steps:" \
    "  open \"${APP_BUNDLE}\"" \
    "  diskhound status"
else
  echo ""
  echo "Installed:"
  echo "  App : ${APP_BUNDLE}"
  echo "  CLI : ${BIN_LINK_DIR}/diskhound"
  echo ""
  echo "Next steps:"
  echo "  open \"${APP_BUNDLE}\""
  echo "  diskhound status"
fi
