# Changelog

Notable changes to **Purr**, the native macOS care utility formerly called Fettle.
This history starts with the rename in 1.6.0. Each version links to its GitHub
release, where the disk image, update ZIP and signed update feed are published.

## [Unreleased]

## [1.6.9] - 2026-12-20

### Fixed

- The preference-migration self-test no longer creates real
  `purr.migration.<UUID>.plist` files in Preferences. Legacy empty migration
  artifacts are also removed on launch and excluded from Maintenance.

## [1.6.8] - 2026-12-20

### Fixed

- Purr's startup-update self-test no longer leaves empty
  `purr.startup-update.<UUID>.plist` files in Preferences. On launch Purr also
  removes legacy empty test artifacts, and Maintenance never lists them as
  leftovers.

## [1.6.7] - 2026-12-20

### Added

- **Select All on every selectable list**: Maintenance's Select All now includes
  reviewable Deep scan candidates; Optimize has Select All / Deselect All for
  running apps, startup agents, safe cleanup items and quick user cache resets;
  Uninstaller review includes app data; and the Health free-memory sheet now
  supports **⌘A / ⌘⇧A** along with its button.
- **Consistent selection scope**: Select All and Deselect All now apply to the
  visible selectable rows in the current search/category filter, preserving
  selections hidden by a filter. Clear still clears everything. Select All is
  disabled when no row is selectable.
- **Sheet-aware Select menu**: **⌘A / ⌘⇧A** now target the active review,
  leftovers or free-memory sheet, and no longer change selections on a hidden
  module while another sheet or window is open.

### Fixed

- An association checkbox can no longer be selected under an unchecked app in
  Uninstaller review.
- Leftovers selection clears when the sheet opens and resets during a rescan;
  removal and Select All are disabled while a leftover scan is running.
- Uninstaller and App Updater Select All now use the same search matching as
  their screens, and App Updater review has a proper Select All / Deselect All
  state.

## [1.6.6] - 2026-12-20

### Added

- **Select all leftovers**: the **Leftovers from removed apps** sheet now has
  **Select All** and **Deselect All**, including the reviewable Deep scan
  candidates in that sheet. Nothing is selected when the sheet opens or when a
  scan finishes, and **Move to Trash…** still requires the existing
  confirmation with the selected count, size, items and Deep scan warning.
  The standard **⌘A** and **⌘⇧A** Select menu commands work while the sheet is
  open.

### Changed

- Deep scan wording now distinguishes the Maintenance page, whose Select All
  skips Deep scan candidates, from the leftovers sheet, where Select All
  deliberately includes every listed item.

## [1.6.5] - 2026-12-20

### Added

- **Startup update checks for Purr**: every launch now checks Purr's signed release
  feed once when configured, instead of waiting 24 hours between checks. The check
  is on by default and can be turned off in Settings → Updates. A newer release
  appears in a dismissible banner across the main window; **Install Update**
  downloads, verifies and installs it, then relaunches Purr. The published feed URL
  and pinned Ed25519 public key now ship in Info.plist, so local and official builds
  can check out of the box.
- **Security check-up in Overview and Scan**: every global Scan now runs the
  read-only Security check-up, includes its progress and waits for it before
  finishing. Overview has a Security check-up strip that shows reading progress,
  names the security items that need attention, reports checks that could not be
  read instead of claiming an all-clear, and gives a compact summary with direct
  access to the full Security page. It also reads when Overview opens without a
  cached result or when that result is over a minute old. Purr still does not
  scan files, block traffic or act as an antivirus.

### Fixed

- Security check-up cancellation now stops the underlying system-tool probes.
- An unreadable socket table or an unknown protection check is reported as
  unreadable instead of producing an "All protections on" all-clear.

## [1.6.4] - 2026-12-20

### Added

- **Clean up broken startup agents automatically** (on by default): Optimize and
  Maintenance now move verified broken personal LaunchAgents — definitions with
  no valid Label or usable program directly inside `~/Library/LaunchAgents` —
  to the Trash during a scan, unload them first and record the automatic
  cleanup in history. Each definition is re-verified right before acting.
  Active agents, system daemons, ignored items, symlinks, unreadable or
  ambiguous definitions and programs on disconnected volumes stay untouched.
  The toggle is in Settings → General.

### Fixed

- The scan, Settings and Help screens now say when verified broken startup
  agents are moved automatically, instead of promising that every change waits
  for confirmation.
- Automatic startup cleanup re-verifies the definition immediately before
  acting, skips loaded agents, and leaves ambiguous or disconnected-volume
  paths for review.

## [1.6.3] - 2026-12-15

### Changed

- UI polish across modules: aligned Settings pickers, a menu bar popover that no
  longer clips when an alert is showing, count pills on Overview module cards,
  matched card heights and cleaner Battery/Drives summaries in Mac Health, steady
  trailing columns in the Uninstaller, and consistent bordered toolbar buttons.
- Security and Optimize check cards share equal heights with bottom-aligned links.
- Extensions groups Chromium and Firefox add-ons under one heading.

### Fixed

- Partial-scan notices now explain how to repair a stale Full Disk Access grant
  after an ad hoc-signed update: remove Purr from the privacy list and add the
  current copy again. Returning from System Settings now rescans automatically.
- Local `make` builds are signed with a stable Developer ID or Apple Development
  identity when one is available, so Full Disk Access survives rebuilds.

## [1.6.2] - 2026-12-14

### Fixed

- Fixed the one-time relaunch after updating from Fettle 1.5.x. The rename helper
  now waits for the updated app to quit, moves `Fettle.app` to `Purr.app`, and
  retries reopening the renamed app until LaunchServices accepts it.
- Existing `Purr.app` installations, including 1.6.0 and 1.6.1, update in place
  normally.

### Release packaging

- Release ZIPs still contain both `Purr.app` and a byte-identical, signed
  `Fettle.app`, so Fettle 1.5.x and Purr 1.6.0 can both install the release.

## [1.6.1] - 2026-12-14

### Fixed

- Fixed in-app updates from Fettle 1.5.x. Its updater required a top-level
  `Fettle.app`, while 1.6.0's ZIP contained only `Purr.app`. Release ZIPs now ship
  both names.
- Update staging now finds the top-level app bundle by its current name and bundle
  identity instead of a fixed filename.
- Added a regression self-test that stages an update archive named `Fettle.app`.

### Added

- Added a one-time migration that renames an installed `Fettle.app` to `Purr.app`
  after an in-place update. Version 1.6.1 renamed the bundle but could exit without
  reopening it; 1.6.2 fixes the relaunch handoff.

## [1.6.0] - 2026-12-14

### Changed

- Renamed the app from **Fettle** to **Purr**, including the app bundle, icon, menu
  bar, in-app copy, screenshots and README.
- Moved the repository and update feed from `Stijnus/fettle` to `Stijnus/purr`. The
  old GitHub URLs redirect to the new repository.
- Kept the bundle identifier `com.fettle.app` so existing installs remain upgrades
  of the same app and update in place.
- Added first-launch data migration: `~/Library/Application Support/Fettle` moves
  to `~/Library/Application Support/Purr`. Settings, the ignore list, history and
  health readings move with it. An existing Purr data folder is never overwritten.
- Preferences under `fettle.*` keys are copied to matching `purr.*` keys when the
  new key is empty. Existing `purr.*` values take priority.

### Known issue

- The 1.6.0 ZIP contained only `Purr.app`. Fettle 1.5.x's updater required
  `Fettle.app` in the archive, so updates from 1.5.x failed. The compatibility
  archive and updater fix shipped in 1.6.1, with the relaunch fix completed in
  1.6.2.

[1.6.4]: https://github.com/Stijnus/purr/releases/tag/v1.6.4
[1.6.3]: https://github.com/Stijnus/purr/releases/tag/v1.6.3
[1.6.2]: https://github.com/Stijnus/purr/releases/tag/v1.6.2
[1.6.1]: https://github.com/Stijnus/purr/releases/tag/v1.6.1
[1.6.0]: https://github.com/Stijnus/purr/releases/tag/v1.6.0
