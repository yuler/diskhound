#!/usr/bin/env bash
set -euo pipefail
: "${VERSION:?}" "${BUILD_NUMBER:?}" "${SPARKLE_PRIVATE_KEY:?}" "${SPARKLE_PUBLIC_KEY:?}"
: "${GITHUB_SHA:?}" "${GITHUB_REPOSITORY:?}" "${RUNNER_TEMP:?}"
export SPARKLE_BIN="$RUNNER_TEMP/sparkle/bin"
tools="$(dirname "$SPARKLE_BIN")"
mkdir -p "$tools" archives
gh release download 2.11.0 -R sparkle-project/Sparkle -p Sparkle-2.11.0.tar.xz -D "$tools"
(
  cd "$tools"
  echo "34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e  Sparkle-2.11.0.tar.xz" | shasum -a 256 -c -
  tar -xf Sparkle-2.11.0.tar.xz
)
# Verify the public key embedded in the app matches the signing credential.
printf '%s' "$SPARKLE_PRIVATE_KEY" | "$SPARKLE_BIN/sign_update" --ed-key-file - -p dist/*.zip > "$tools/signature"
swift scripts/release/check-key.swift "$tools/signature" dist/*.zip
cp dist/*.zip archives/
gh release list --exclude-drafts --exclude-pre-releases --limit 5 --json tagName --jq '.[].tagName' > "$tools/bases"
while read -r tag; do
  [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || continue
  gh release download "$tag" --pattern "Diskhound-${tag#v}.zip" --dir archives || echo "::warning::No delta baseline for $tag"
done < "$tools/bases"
if [[ -s "$tools/bases" ]]; then
  git log --first-parent --format="%s" "$(head -1 "$tools/bases")..HEAD" > "$tools/changes"
else
  git log -1 --format="%s" > "$tools/changes"
fi
python3 -c 'import html,sys;print("<pre>"+html.escape(open(sys.argv[1]).read())+"</pre>")' "$tools/changes" > "archives/Diskhound-$VERSION.html"
bash scripts/release/feed.sh archives dist
python3 scripts/release/homebrew.py
(cd dist && shasum -a 256 ./* > ../SHA256SUMS && mv ../SHA256SUMS .)
tag="v$VERSION"
# A retry may only resume a draft belonging to this exact commit.
if gh release view "$tag" --json apiUrl --jq .apiUrl > "$tools/url"; then
  gh api "$(cat "$tools/url")" > "$tools/metadata"
  python3 -c 'import json,os,sys; r=json.load(open(sys.argv[1])); sys.exit(0 if r["draft"] and r["target_commitish"]==os.environ["GITHUB_SHA"] else "Existing release is immutable")' "$tools/metadata"
else
  if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then echo "Tag exists" >&2; exit 1; fi
  gh release create "$tag" --draft --target "$GITHUB_SHA" --title "Diskhound $VERSION" --generate-notes
fi
gh release upload "$tag" dist/* --clobber
gh api "$(gh release view "$tag" --json apiUrl --jq .apiUrl)" > "$tools/assets"
python3 - "$tools/assets" <<'PY'
import json,sys,hashlib,pathlib
assets={a["name"]: a for a in json.load(open(sys.argv[1]))["assets"]}
for p in pathlib.Path("dist").iterdir():
    a=assets[p.name]
    if a["size"] != p.stat().st_size or a.get("digest") != "sha256:"+hashlib.sha256(p.read_bytes()).hexdigest():
        raise ValueError("Asset verification failed for "+p.name)
PY
gh release edit "$tag" --draft=false --latest
