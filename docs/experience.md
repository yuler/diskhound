# Diskhound for macOS

[Board 01](../prototypes/01-macos/) defines the three tabs in the 660 × 420 window. The window and menu bar popover follow the system appearance. Reduce Motion disables the animated transitions.

## Home and menu bar

The ring shows available space in its center and the proportion used around the edge. The progress bar uses the same proportion. The capacity chart offers 24 hours, 7 days and 30 days of samples. Switch the range to reload local history.

Home and the menu bar list up to three watched folders ranked by growth over 24 hours. A dash means the folder lacks a baseline. Missing, partial and denied measurements stay out of the ranking. Open Settings → Folders to see their status.

## Local signing

`mise run macos:install` builds and verifies a signed app before stopping the installed copy. For a first install with multiple identities, run `security find-identity -v -p codesigning` and choose an Apple Development or Developer ID Application fingerprint. Run `DISKHOUND_SIGN_IDENTITY=<fingerprint> mise run macos:install` with that fingerprint. Subsequent installs reuse the installed certificate. Changing signing identity or replacing an ad hoc build may require granting access again.

For local Developer ID signing, put the credentials in the Git-ignored `.env` at the repository root and restrict access with `chmod 600 .env`. Use `DISKHOUND_SIGN_ENV` to specify another file. Without a signing file, the installer looks in Keychain. The installer reads only the base64 `MACOS_CERTIFICATE` (or `MACOS_CERTIFICATE_P12`), `MACOS_CERTIFICATE_PASSWORD` and optional `MACOS_DEVELOPER_ID_G2_CA_BASE64`. It uses a temporary keychain and deletes it after signing. An explicit `DISKHOUND_SIGN_IDENTITY` overrides this setting. Local installation does not submit anything for notarization.

## Folder access

New installations watch Downloads, Trash, Desktop and Movies. Configurations matching the original default lists migrate automatically. Customized lists and intentionally removed folders survive a restart.

Open Folder access from Home or the menu bar. Choose Allow access beside each protected folder and continue to let macOS request permission. Skip keeps the folder in Settings and excludes it from app scans. Use Retry access to re-enable it. If access was denied, check System Settings → Privacy & Security → Files and Folders. Trash may require Full Disk Access, which grants broader access. You can leave Trash disabled. Diskhound restarts after a successful folder grant. After changing access in System Settings, choose Restart Diskhound if macOS has not already restarted it.

The app remembers these choices locally. The CLI reads the configured folder list and runs with the permissions of its calling process.

## Cleanups

Choose a card and confirm a single cleanup. Scroll for additional recipes. Stop interrupts the active command. A result appears on the card and the app refreshes disk measurements. Errors include the exit code. Check the command before approving a custom recipe. Create or edit a custom recipe in a sheet.

## Settings and shortcuts

General manages startup, menu bar and Dock visibility, units, language and updates. Monitoring sets thresholds, sample intervals and retention. Alerts configures notifications, command hooks, webhooks and cooldown. Config opens the TOML files and contains the CLI installer.

Open Settings → Shortcuts to view the two-column shortcut sheet while Diskhound is active.

- ⌘1 opens Home, ⌘3 opens Cleanups, ⌘, opens Settings and ⌘W closes the window.
- ⌘R scans, ⇧⌘C copies the summary, ⌘N creates a cleanup and ⇧⌘/ opens help.
