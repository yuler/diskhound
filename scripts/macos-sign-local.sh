#!/usr/bin/env bash
# Local installations keep the same signing identity across rebuilds.
set -euo pipefail
app="${1:?staged app required}"
installed="${2:?installed app path required}"
identity="${DISKHOUND_SIGN_IDENTITY:-}"
env_file="${3:-}"
sign_flags=(--timestamp=none)

# Read only the local signing fields. Never execute .env as shell code.
read_field() {
  awk -v key="$1" 'index($0, key "=") == 1 {
    value = substr($0, length(key)+2)
    sub(/\r$/, "", value)
    if (value ~ /^".*"$/) value = substr(value, 2, length(value)-2)
    print value
    exit
  }' "$env_file"
}

if [[ -z "$identity" && -n "$env_file" ]]; then
  umask 077
  work="$(mktemp -d)"
  keychain="$work/local.keychain-db"
  trap 'security delete-keychain "$keychain" >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
  certificate="$(read_field MACOS_CERTIFICATE)"
  if [[ -z "$certificate" ]]; then certificate="$(read_field MACOS_CERTIFICATE_P12)"; fi
  printf '%s' "${certificate:?Missing macOS certificate}" | base64 -D > "$work/cert.p12"
  pass="$(openssl rand -hex 32)"
  security create-keychain -p "$pass" "$keychain"
  security unlock-keychain -p "$pass" "$keychain"
  security import "$work/cert.p12" -k "$keychain" -P "$(read_field MACOS_CERTIFICATE_PASSWORD)" -T /usr/bin/codesign
  issuer="$(read_field MACOS_DEVELOPER_ID_G2_CA_BASE64)"
  if [[ -n "$issuer" ]]; then
    printf '%s' "$issuer" | base64 -D > "$work/issuer.cer"
    security import "$work/issuer.cer" -k "$keychain"
  fi
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$keychain" >/dev/null
  identity="$(security find-identity -v -p codesigning "$keychain" | awk '/"Developer ID Application:/ {print $2}')"
  sign_flags+=(--keychain "$keychain" --options runtime)
elif [[ -z "$identity" ]]; then
  identities="$(security find-identity -v -p codesigning |
    awk '/"Apple Development:|"Developer ID Application:/ {print $2}')"
  if [[ -d "$installed" ]] && codesign -d --extract-certificates="$(dirname "$app")/cert" "$installed" 2>/dev/null &&
     [[ -s "$(dirname "$app")/cert0" ]]; then
    identity="$(shasum -a 1 "$(dirname "$app")/cert0" | awk '{print toupper($1)}')"
    if ! grep -Fxq "$identity" <<< "$identities"; then
      echo "Installed signing identity is unavailable. Set DISKHOUND_SIGN_IDENTITY to change it." >&2
      exit 1
    fi
  else
    identity="$identities"
  fi
fi
if [[ ! "$identity" =~ ^[A-Fa-f0-9]{40}$ ]]; then
  echo "Set DISKHOUND_SIGN_IDENTITY to one SHA-1 fingerprint from security find-identity -v -p codesigning." >&2
  exit 1
fi

sign() {
  codesign --force --sign "$identity" "${sign_flags[@]}" "$@"
}
framework="$app/Contents/Frameworks/Sparkle.framework"
for helper in "$framework"/Versions/B/XPCServices/*.xpc; do
  sign --preserve-metadata=entitlements "$helper"
done
sign "$framework/Versions/B/Autoupdate"
sign "$framework/Versions/B/Updater.app"
sign "$framework"
sign "$app/Contents/MacOS/diskhound"
sign "$app"
codesign --verify --deep --strict "$app"
