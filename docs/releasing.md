# Shipping Diskhound

Merge the distribution changes last. Only trusted main runs have release credentials. macOS and packaging changes trigger Publish macOS. Website-only changes redeploy Pages. A manual run on main retries an unpublished commit. Successful runs with an existing version can redeploy without another tag.

## One-time setup

Set GitHub Actions secrets on the release repository. The Apple inputs are MACOS_CERTIFICATE (base64 Developer ID Application P12 including its private key), MACOS_CERTIFICATE_PASSWORD, optional MACOS_DEVELOPER_ID_G2_CA_BASE64, APP_STORE_CONNECT_API_KEY_BASE64 (base64 P8), APP_STORE_CONNECT_KEY_ID and APP_STORE_CONNECT_ISSUER_ID.

Use a backed-up Sparkle EdDSA key pair. SPARKLE_PRIVATE_KEY is the exported Sparkle private key text with no extra base64 encoding. SPARKLE_PUBLIC_KEY is the base64 public key as an Actions variable or secret. Keep both stable across releases. Do not upload a shell exports file. Repository settings are independent of the local shell.

Every release contains a Cask and Formula. To sync them into a dedicated Homebrew tap, configure HOMEBREW_TAP as an Actions variable in owner/homebrew-name form and HOMEBREW_TAP_TOKEN as a secret with write access to that tap. The tap job stays off without the variable. It commits the generated files to the tap default branch. Use a repository that permits this automation.

## Checks and recovery

Run the following from macos on a Mac with Xcode. The smoke test generates disposable keys and two ad hoc bundles, verifies feed and archive signatures, applies the delta and compares files and symlinks. Ad hoc bundles can trigger an identity warning. Only a real signed upgrade validates Developer ID continuity and notarization.

```sh
swift test
swift build
tools=$(find .build/artifacts -name generate_appcast -type f -print -quit)
SPARKLE_BIN="$(dirname "$tools")" bash ../scripts/release/smoke.sh "$(swift build --show-bin-path)"
python3 -B -m unittest discover -s ../scripts/release
```

- The first public build is v0.1.0. Subsequent bumps use the highest change since the last stable release. Use release:major, release:minor or release:patch on a PR for an explicit override. Build numbers follow main commit count plus one. Keep main history intact.
- Install the first signed DMG manually. Use Check for Updates to test the next signed build. The feed contains the current release, its full ZIP and up to five deltas. GitHub Releases keeps the earlier ZIPs.
- If uploading fails, rerun the same commit. A draft must match its target SHA. Resolve abandoned drafts before publishing another commit with that version. Published tags stay immutable.
- For a Pages failure, rerun Deploy Website to GitHub Pages. It restores the exact signed feed from the release and verifies its public digest after deployment. Never edit XML by hand. To withdraw a bad version, remove it from stable distribution, redeploy the preceding feed and publish a higher corrective version.
