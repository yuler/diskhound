#!/usr/bin/env bash
# Local or CI test with a temporary key. No credentials or uploads.
set -euo pipefail
umask 077
products="${1:?build products required}"
cli_bin="${2:-}"
: "${SPARKLE_BIN:?}"
temp="$(mktemp -d /tmp/dh-fixture.XXXXXX)"
trap 'rm -rf "$temp"' EXIT
swift -e 'import CryptoKit; import Foundation; let k = Curve25519.Signing.PrivateKey();print(k.rawRepresentation.base64EncodedString());print(k.publicKey.rawRepresentation.base64EncodedString())' > "$temp/keys"
SPARKLE_PRIVATE_KEY="$(head -1 "$temp/keys")"
SPARKLE_PUBLIC_KEY="$(tail -1 "$temp/keys")"
export SPARKLE_PRIVATE_KEY SPARKLE_PUBLIC_KEY
umask 022
mkdir "$temp/archives" "$temp/out"
for n in 1 2; do
  export VERSION="0.1.$n" BUILD_NUMBER="34000$n"
  bash ../scripts/macos-bundle.sh "$products" "$temp/Diskhound.app" release "$cli_bin"
  codesign -fs - --deep "$temp/Diskhound.app"
  ditto -c -k --sequesterRsrc --keepParent "$temp/Diskhound.app" "$temp/archives/Diskhound-$VERSION.zip"
done
cp "$temp/archives/Diskhound-$VERSION.zip" "$temp/out/"
printf %s "$SPARKLE_PRIVATE_KEY" | "$SPARKLE_BIN/sign_update" --ed-key-file - -p "$temp/out/"*.zip > "$temp/sig"
swift ../scripts/release/check-key.swift "$temp/sig" "$temp/out/"*.zip
bash ../scripts/release/feed.sh "$temp/archives" "$temp/out"
ls -lh "$temp/out"
ditto -x -k "$temp/archives/Diskhound-0.1.1.zip" "$temp/old"
"$SPARKLE_BIN/BinaryDelta" apply "$temp/old/Diskhound.app" "$temp/new.app" "$temp/out/"*.delta
python3 - "$temp/Diskhound.app" "$temp/new.app" <<'PY'
from pathlib import Path
import hashlib,sys,os
def files(root):
 return {p.relative_to(root):os.readlink(p) if p.is_symlink() else hashlib.sha256(p.read_bytes()).hexdigest() for p in Path(root).rglob("*") if p.is_symlink() or p.is_file()}
assert files(sys.argv[1])==files(sys.argv[2])
PY
codesign --verify --deep --strict "$temp/new.app"
echo 'Patch applies and matches new app'
