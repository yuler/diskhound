#!/usr/bin/env bash
# Generate a single new release entry. Only the full signed ZIP and its deltas go in the feed.
set -euo pipefail
: "${SPARKLE_PRIVATE_KEY:?}" "${SPARKLE_BIN:?}" "${VERSION:?}" "${BUILD_NUMBER:?}"
archives="$1"
output="$2"
prefix="https://github.com/yuler/diskhound/releases/download/v$VERSION/"
mkdir -p "$output"
archive="$archives/Diskhound-$VERSION.zip"
test -f "$archive"
generate() {
  printf '%s' "$SPARKLE_PRIVATE_KEY" | "$SPARKLE_BIN/generate_appcast" --ed-key-file - \
    --download-url-prefix "$prefix" --versions "$BUILD_NUMBER" --maximum-deltas "$1" \
    --embed-release-notes --link https://diskhound.yuler.dev/ "$archives"
}
if ! generate 5; then
  # Retry in a clean folder without any old archives.
  fallback="$(mktemp -d)"
  cp "$archive" "$fallback/"
  archives="$fallback"
  generate 0
fi
cp "$archives/appcast.xml" "$output/"
for delta in "$archives"/*.delta; do
  if [[ -f "$delta" ]]; then cp "$delta" "$output/"; fi
done
python3 "$(dirname "$0")/verify.py" "$output" "$VERSION" "$BUILD_NUMBER"
