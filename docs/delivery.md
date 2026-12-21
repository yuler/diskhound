# Delivery and release plan

Design Q11–13, Q23–27 and Q33–38. This document describes planned work. No release is triggered by this plan.

## Review sequence

Use a dedicated worktree from freshly fetched origin/main per PR. Review the disposable HTML prototype before SwiftUI implementation. Keep the interactive experiments on the prototype branch. Verify swift test and swift build for each Swift change, run website checks for web edits and validate shell scripts and Actions separately.

| PR  | Scope    | Acceptance check                                                                |
| --- | -------- | ------------------------------------------------------------------------------- |
| 01  | core     | Migrate a copy of old history, test failed reads, overlapping scans and wake.   |
| 02  | macos    | Exercise native menus, Settings reuse, login item and keyboard focus.           |
| 03  | macos    | Exercise tray links, sidebar collapse and overview in EN/ZH, light and dark.    |
| 04  | explorer | Verify filters, time selection, drill-down cancellation and inaccessible paths. |
| 05  | cleanups | Test duplicate targets, risky confirmation, stop, failure and measured changes. |
| 06  | activity | Replay sparse, stable and spiky histories and check pruning and redaction.      |
| 07  | design   | Check keyboard, VoiceOver, Reduce Motion, idle CPU and transitions.             |
| 08  | release  | Dry-run two signed builds, upgrade paths, Pages retry and Homebrew install.     |

## Release contract

- Maintain macOS 14 and build Universal arm64 + x86_64 app, embedded CLI and standalone CLI. Validate architectures including embedded frameworks. Keep bundle identity, configuration and data paths stable. Offer an explicit CLI symlink install without overwriting a Homebrew binary.
- After main CI passes, serialize releases and compare the last published tag with the tested commit. Skip docs, website and CI-only changes unless explicitly requested. Initial public version v0.1.0. Explicit release labels override defaults. Breaking changes bump major, ✨ minor, fixes, polish and performance patch. Use the highest qualifying bump across unreleased changes. Fail on conflicting labels. Assign a unique increasing CFBundleVersion, above local build 1. Persist the version, commit and build for retries.
- Restrict release secrets to trusted publishing jobs. Use a temporary keychain, Developer ID Application, hardened runtime, notarization and stapling. Keep Apple credentials and Sparkle EdDSA signing keys separate. Store only the Sparkle public key in the app. Back up private keys outside the repository. Never print secrets. Verify signing, Gatekeeper assessment, notarization, archive integrity and checksum before publication. Missing credentials block release. PR builds use no release secrets.
- Generate a DMG for humans and a ZIP preserving symlinks for Sparkle. Retain original, signed historical ZIPs. Generate and sign appcast and useful deltas from up to five preceding releases. First install is manual. Missing or failed deltas must leave a verified full update. Verify a previous install, an unsupported baseline and a deliberately unavailable delta. Never publish an invalid feed. Default to automatic checks with user confirmation, offer automatic downloads, manual check, notes and skip. Stable only. Defer restart during active cleanups.
- Stage artifacts and checksums in a draft, verify assets, then publish the matching tag and release. Resume failed uploads for the same commit without moving a public tag. Attach signed update metadata to the release for repeat deployments. Publish Cask and standalone Formula using checksums from the verified artifacts. Confirm tap ownership and write access before enabling. Never embed credentials in tap URLs.
- Call a reusable Pages workflow directly after release. Keep web-only pushes and manual runs. Both deployment paths rebuild from the latest verified published metadata, preserving the signed appcast byte for byte. Serialize deployments and reject stale versions. Before the first release omit unavailable links. Serve appcast.xml, releases.json, changelog, version, date, minimum OS, architecture, SHA-256 and download/install links at https://diskhound.yuler.dev/. Host binaries on GitHub Releases. Smoke-test feed signatures and public URLs. Retry Pages independently without a new version. Restore the prior verified site if post-deploy checks fail.
- For a faulty release, withdraw its feed entry, prevent later web builds from restoring it and ship a higher fixed build. Keep prior signed assets. Test a failed publish and a repeated deployment before enabling automatic releases.

Primary references: [Sparkle publishing](https://sparkle-project.org/documentation/publishing/), [delta updates](https://sparkle-project.org/documentation/delta-updates/), [workflow triggers](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow).
