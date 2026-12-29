#!/usr/bin/env bash
# Run only on an ephemeral macOS runner after tests pass.
set -euo pipefail
: "${MACOS_CERTIFICATE:?}" "${MACOS_CERTIFICATE_PASSWORD:?}" "${APP_STORE_CONNECT_API_KEY_BASE64:?}"
: "${APP_STORE_CONNECT_KEY_ID:?}" "${APP_STORE_CONNECT_ISSUER_ID:?}" "${SPARKLE_PUBLIC_KEY:?}"
: "${VERSION:?}" "${BUILD_NUMBER:?}" "${RUNNER_TEMP:?}"
work="$(mktemp -d "$RUNNER_TEMP/diskhound.XXXXXXXX")"
keychain="$work/release.keychain-db"
pass="$(openssl rand -hex 32)"
trap 'security delete-keychain "$keychain" >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
(
  umask 077
  printf %s "$MACOS_CERTIFICATE" | base64 -D > "$work/cert.p12"
  printf %s "$APP_STORE_CONNECT_API_KEY_BASE64" | base64 -D > "$work/AuthKey.p8"
)
security create-keychain -p "$pass" "$keychain"
security set-keychain-settings -lut 7200 "$keychain"
security unlock-keychain -p "$pass" "$keychain"
security import "$work/cert.p12" -k "$keychain" -P "$MACOS_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
if [[ -n "${MACOS_DEVELOPER_ID_G2_CA_BASE64:-}" ]]; then
  printf %s "$MACOS_DEVELOPER_ID_G2_CA_BASE64" | base64 -D > "$work/issuer.cer"
  security import "$work/issuer.cer" -k "$keychain"
fi
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$keychain" >/dev/null
identity="$(security find-identity -v -p codesigning "$keychain" | awk '/Developer ID Application:/ {print $2}')"
[[ "$identity" =~ ^[A-F0-9a-f]{40}$ ]] || { echo "Expected one Developer ID Application identity" >&2; exit 1; }
sign() {
  codesign --force --options runtime --timestamp --keychain "$keychain" --sign "$identity" "$1"
}
notarize() {
  xcrun notarytool submit "$1" --key "$work/AuthKey.p8" --key-id "$APP_STORE_CONNECT_KEY_ID" \
    --issuer "$APP_STORE_CONNECT_ISSUER_ID" --wait --timeout 30m --output-format json > "$work/result.json"
  python3 -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))["status"] == "Accepted" else "Notarization failed")' "$work/result.json"
}
out="$PWD/dist"
mkdir -p "$out" "$work/image"
app="$work/image/Diskhound.app"
bash scripts/macos-bundle.sh "$1" "$app" release "${2:-}"
framework="$app/Contents/Frameworks/Sparkle.framework"
for file in "$app/Contents/MacOS/"* "$framework/Sparkle"; do lipo -verify_arch arm64 x86_64 "$file"; done
# Keep Sparkle's sandbox entitlements on its XPC services.
for helper in "$framework"/Versions/B/XPCServices/*.xpc; do
  codesign --force --options runtime --preserve-metadata=entitlements --timestamp --keychain "$keychain" --sign "$identity" "$helper"
done
sign "$framework/Versions/B/Autoupdate"
sign "$framework/Versions/B/Updater.app"
sign "$framework"
cli="$app/Contents/MacOS/diskhound"
sign "$cli"
sign "$app"
codesign --verify --deep --strict "$app"
ditto -c -k --keepParent "$app" "$work/submit.zip"
notarize "$work/submit.zip"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute "$app"
ditto -c -k --sequesterRsrc --keepParent "$app" "$out/Diskhound-$VERSION.zip"
tar -czf "$out/diskhound-cli-$VERSION.tar.gz" -C "$app/Contents/MacOS" diskhound
ln -s /Applications "$work/image/Applications"
dmg="$out/Diskhound-$VERSION.dmg"
hdiutil create -volname Diskhound -srcfolder "$work/image" -format UDZO "$dmg"
sign "$dmg"
notarize "$dmg"
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
