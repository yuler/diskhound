#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MACOS_DIR="${ROOT_DIR}/macos"
BUILD_DIR="${1:?build products required}"
APP_BUNDLE="${2:?destination required}"
MODE="${3:-}"
CLI_BIN="${4:-}"

APP_BIN="$BUILD_DIR/DiskhoundApp"
if [[ -z "${CLI_BIN}" ]]; then
  if [[ -x "$BUILD_DIR/diskhound" ]]; then
    CLI_BIN="$BUILD_DIR/diskhound"
  elif [[ -x "${ROOT_DIR}/cli/target/release/diskhound" ]]; then
    CLI_BIN="${ROOT_DIR}/cli/target/release/diskhound"
  elif [[ -x "${ROOT_DIR}/cli/target/debug/diskhound" ]]; then
    CLI_BIN="${ROOT_DIR}/cli/target/debug/diskhound"
  else
    echo "Expected diskhound CLI binary not found (pass path as arg 4 or build cli/ first)" >&2
    exit 1
  fi
fi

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
    <key>NSDownloadsFolderUsageDescription</key>
    <string>Monitor the size of your Downloads folder to show disk usage changes.</string>
    <key>NSDesktopFolderUsageDescription</key>
    <string>Monitor the size of your Desktop folder to show disk usage changes.</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>Measure watched folders in Documents to show disk usage changes.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

mkdir -p "$APP_BUNDLE/Contents/Frameworks"
ditto "$BUILD_DIR/Sparkle.framework" "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"

plist="$APP_BUNDLE/Contents/Info.plist"
if [[ "$MODE" == "dev" ]]; then
  plutil -replace CFBundleIdentifier -string dev.yuler.diskhound.dev "$plist"
  plutil -replace CFBundleName -string "Diskhound Dev" "$plist"
  plutil -insert CFBundleDisplayName -string "Diskhound Dev" "$plist"
  plutil -replace CFBundleShortVersionString -string "0.1.0-dev" "$plist"
  if [[ -f "${MACOS_DIR}/Resources/AppIcon-Dev.icns" ]]; then
    cp -f "${MACOS_DIR}/Resources/AppIcon-Dev.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
  fi
  rm -f "${APP_BUNDLE}/Contents/Resources/AppIcon-Dev.icns"
elif [[ "$MODE" == "release" ]]; then
  plutil -replace CFBundleShortVersionString -string "${VERSION:?}" "$plist"
  plutil -replace CFBundleVersion -string "${BUILD_NUMBER:?}" "$plist"
  plutil -insert SUPublicEDKey -string "${SPARKLE_PUBLIC_KEY:?}" "$plist"
  plutil -insert SUFeedURL -string https://diskhound.yuler.dev/appcast.xml "$plist"
  plutil -insert SUEnableAutomaticChecks -bool YES "$plist"
  plutil -insert SUAutomaticallyUpdate -bool NO "$plist"
  plutil -insert SURequireSignedFeed -bool YES "$plist"
  rm -f "${APP_BUNDLE}/Contents/Resources/AppIcon-Dev.icns"
else
  rm -f "${APP_BUNDLE}/Contents/Resources/AppIcon-Dev.icns"
fi

plutil -lint "$plist" >/dev/null
touch "$APP_BUNDLE"
