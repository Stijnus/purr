<p align="center">
  <img src="docs/brand/hero.png" alt="Purr — care for your Mac, calmly" width="100%">
</p>

<p align="center">
  <b>Care for your Mac, calmly.</b><br>
  A native macOS care utility: disk cleanup, maintenance, uninstaller, app updates,<br>
  privacy cleanup, a security check-up and live Mac Health in one app.
</p>

<p align="center">
  <a href="https://github.com/Stijnus/purr/releases/latest">
    <img src="https://img.shields.io/badge/Download-macOS%20app-1FB59A?style=for-the-badge&logo=apple&logoColor=white" alt="Download the macOS app">
  </a>
  <a href="#build-from-source">
    <img src="https://img.shields.io/badge/Build-from%20source-0B6C68?style=for-the-badge&logo=swift&logoColor=white" alt="Build from source">
  </a>
</p>

<p align="center">
  <img src="https://img.shields.io/github/v/release/Stijnus/purr?style=flat-square&color=1FB59A&label=release" alt="Latest release">
  <img src="https://img.shields.io/badge/macOS-14%2B-0B6C68?style=flat-square&logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-1FB59A?style=flat-square&logo=swift&logoColor=white" alt="Swift, SwiftUI and AppKit">
  <img src="https://img.shields.io/badge/license-MIT-0B6C68?style=flat-square" alt="MIT license">
  <img src="https://img.shields.io/badge/telemetry-none-1FB59A?style=flat-square" alt="No telemetry">
</p>

<p align="center">
  <sub>Scans stay on the Mac. No account, no administrator password, nothing uploaded.<br>
  The only network requests are update checks: Purr's own signed feed and, when you run App Updater, each app's own feed.</sub>
</p>

---

## Contents

[Screens](#screens) · [What's inside](#whats-inside) · [Disk Cleanup](#disk-cleanup) ·
[Mac Health](#mac-health) · [Security](#security) · [App Updater](#app-updater) · [Settings](#settings) · [Safety model](#safety-model) ·
[Install](#install) · [Renamed from Fettle](#renamed-from-fettle) · [Changelog](CHANGELOG.md) ·
[Build from source](#build-from-source) · [Tests](#tests) · [Limitations](#limitations) ·
[Development](#development) · [Project layout](#project-layout) · [License](#license)

## Screens

Purr is one window with a sidebar: an overview, twelve care tools and a menu bar
popover. Every screen is a real capture of the built app in light appearance — the
Login Items and Maintenance lists use a sample account so no personal paths appear.
The App Updater Review uses a sample update feed for a fictitious app so the sheet
is reproducible when no real update is waiting. A complete dark appearance and
English/Dutch interface strings ship too.

<a href="docs/screenshots/overview.webp"><img src="docs/screenshots/overview.webp" alt="Purr Overview: disk usage, Mac Health strip, last scan and results by module" width="100%"></a>

| Disk Cleanup | Mac Health |
| :---: | :---: |
| <a href="docs/screenshots/disk-cleanup.webp"><img src="docs/screenshots/disk-cleanup.webp" alt="Disk Cleanup grouped by category with sizes and paths" width="420"></a> | <a href="docs/screenshots/mac-health.webp"><img src="docs/screenshots/mac-health.webp" alt="Mac Health overview with CPU, memory, disk, network and battery" width="420"></a> |
| <sub>User caches, logs, crash reports and Trash — grouped, sized, reviewable.</sub> | <sub>Live readings that never change a setting.</sub> |

| Uninstaller | App Updater |
| :---: | :---: |
| <a href="docs/screenshots/uninstaller.webp"><img src="docs/screenshots/uninstaller.webp" alt="Uninstaller listing apps with associated file counts and sizes" width="420"></a> | <a href="docs/screenshots/app-updater.webp"><img src="docs/screenshots/app-updater.webp" alt="App Updater showing current and latest versions" width="420"></a> |
| <sub>Apps and their files, matched by exact bundle identifier only.</sub> | <sub>Each app's own update feed — Purr never runs an installer.</sub> |

| Privacy | Maintenance |
| :---: | :---: |
| <a href="docs/screenshots/privacy.webp"><img src="docs/screenshots/privacy.webp" alt="Privacy listing browser caches, cookies and history by profile" width="420"></a> | <a href="docs/screenshots/maintenance.webp"><img src="docs/screenshots/maintenance.webp" alt="Maintenance findings with evidence for each item" width="420"></a> |
| <sub>Browser data by profile. Passwords are never read.</sub> | <sub>Every finding carries evidence; uncertain items stay informational.</sub> |

| Extensions | Login Items |
| :---: | :---: |
| <a href="docs/screenshots/extensions.webp"><img src="docs/screenshots/extensions.webp" alt="Extensions listing system extensions, Safari extensions and browser add-ons" width="420"></a> | <a href="docs/screenshots/login-items.webp"><img src="docs/screenshots/login-items.webp" alt="Login Items listing user LaunchAgents with enable and disable" width="420"></a> |
| <sub>System extensions, Safari extensions and browser add-ons.</sub> | <sub>User LaunchAgents are reversible; system daemons are never touched.</sub> |

| Security |
| :---: |
| <a href="docs/screenshots/security.webp"><img src="docs/screenshots/security.webp" alt="Security page with firewall, FileVault, Gatekeeper, XProtect and live network activity" width="600"></a> |
| <sub>Built-in protections and live network activity, read-only — not an antivirus.</sub> |

| Sleep & Power | Permanent Delete |
| :---: | :---: |
| <a href="docs/screenshots/sleep-power.webp"><img src="docs/screenshots/sleep-power.webp" alt="Sleep and Power read-only view of pmset settings" width="420"></a> | <a href="docs/screenshots/permanent-delete.webp"><img src="docs/screenshots/permanent-delete.webp" alt="Permanent Delete drop area with a typed confirmation" width="420"></a> |
| <sub>A read-only <code>pmset</code> view with routes into System Settings.</sub> | <sub>Separate from the Trash, with a typed confirmation and honest warnings.</sub> |

| Settings | Menu bar |
| :---: | :---: |
| <a href="docs/screenshots/settings.webp"><img src="docs/screenshots/settings.webp" alt="Purr settings for appearance, language and monitoring" width="420"></a> | <a href="docs/screenshots/menu-bar.webp"><img src="docs/screenshots/menu-bar.webp" alt="Purr menu bar popover with live readings and quick actions" width="300"></a> |
| <sub>Appearance, language, monitoring, alerts, ignore list and updates.</sub> | <sub>Live readings, Scan, Quit Selected Apps and Eject All — one click away.</sub> |

## What's inside

The name is the promise: a healthy Mac, well looked after, purrs.

| Module | What it does |
| --- | --- |
| **Overview** | Disk usage, a unified snapshot block (live **Mac Health**, read-only **Security check-up**, and clickable **Updates** strip across Apps, Homebrew & CLI Tools), last scan, global search across all modules (including Homebrew packages and CLI tools), and results by module. One **Scan** action, and a clear separation between estimated removable bytes, bytes moved to the Trash and macOS's reported free space. When a scan could not read something, Overview says so and the module shows the skipped path and reason. |
| **Disk Cleanup** | User caches, old logs, crash reports, temporary files and the current user's Trash, grouped by category and location. A separate large-file view scans folders you choose. Trash is emptied only through its own confirmed action. |
| **Optimize (Speed Up & Optimize)** | Checks real laptop bottlenecks — memory pressure and swap, CPU and thermal throttling (including Spotlight/Time Machine activity), Low Power Mode, disk headroom and local Time Machine snapshots, startup agents, caches and uptime — then lets you review and run safe, non-admin optimizations: quit heavy background apps, reversibly disable user LaunchAgents, move caches and broken startup plists to the Trash, and optionally refresh user Quick Look and Directory Service caches. Verified broken personal LaunchAgents move to the Trash automatically by default (toggle in Settings). Each selectable section has its own Select All / Deselect All. Measures memory and free space before and after. |
| **Maintenance** | Broken user-owned aliases, invalid personal LaunchAgents, broken preference lists and confirmed leftovers from removed apps. Every finding carries evidence; uncertain items stay informational. Deep scan candidates can be selected explicitly with Select All or one at a time, with the same confirmation before anything moves to the Trash. |
| **Uninstaller** | Apps from `/Applications`, `~/Applications` and folders you add. Associated files are matched by exact bundle identifier only, including the `SDMHelpData` and Adobe AIR `ELS` leftover roots. Shared containers are excluded. A separate leftover scan covers apps that were already removed; its sheet and the app review both support Select All. Review Select All includes app data, while associations stay disabled under unchecked apps. |
| **App Updater** | Three native tabs — **Apps** (Sparkle, Homebrew Casks, Electron, GitHub Releases, App Store & macOS), **Homebrew** (full CLI formula & cask updates, installed browser, catalog search/install, pin/unpin, cleanup, autoremove & doctor), and **CLI Tools** (auto-detected standalone agents like `agy`, `codex`, `claude`, `opencode`, plus global `npm`, `pnpm`, `uv` and `pipx` packages). Direct no-shell execution with confirmation alerts, smart error summaries, Review sheet, and Skip Version. |
| **Mac Health** | Live CPU, memory, disk, battery and network pages, plus a persisted Activity page. Trend lines, per-core load, top process lists, quit/force-quit with confirmation, SMART drive data, Eject All and six alert kinds. |
| **Extensions** | System extensions reported by `systemextensionsctl`, Safari extensions where discoverable, and Chrome, Edge, Opera and Firefox add-ons read from their profiles. Management opens the supported settings surface. |
| **Login Items** | User LaunchAgents with reversible enable/disable through `launchctl`, plus the macOS background items `sfltool` can report. System daemons are never modified. |
| **Privacy** | Browser cache, cookies/site data, browsing history and download history by browser and profile, with sign-out explanations. Download files are preserved and passwords are never read. |
| **Sleep & Power** | A read-only `pmset` view of battery and power-adapter settings, differences, sleep/recovery files, a link to the live Battery page and routes into System Settings. |
| **Security** | A read-only check of the firewall (state, stealth mode, app rules), FileVault, System Integrity Protection, Gatekeeper, XProtect versions and automatic security updates, plus sharing services and a live view of your apps' listening ports and TCP connections. Each item links to its System Settings page. The same check-up runs in every global Scan from Overview; opening Overview or Security reads when there is no cached result or the cached result is over a minute old. Overview calls out security items that need attention and reports checks it could not read instead of showing an all-clear. Purr is not an antivirus and never changes a security setting. |
| **Permanent Delete** | A separate drag-and-drop screen: exact paths and sizes, a typed confirmation, per-item results, and a clear warning about SSD wear levelling, APFS snapshots, backups and cloud copies. |
| **Menu bar** | A popover with live readings, Scan, Quit Selected Apps, Eject All, settings and an at-a-glance battery/drive/busiest-process summary. Background mode keeps Purr available after the window closes. |

## Disk Cleanup

Purr looks at what an ordinary care utility can safely clean for *your* account —
caches, logs, crash reports, temporary files — and keeps backups, signed app
resources and personal documents out of routine cleanup. Results are grouped by
category and location, with sizes and paths, and each group explains what happens
when it is removed.

- Selections start empty; **Select All** is always followed by a review.
- Skipped files are listed with the path and the reason, never silently dropped.
- The Trash is a separate category with its own confirmed **Empty Trash** action.
- A large-file view scans only the folders you pick, with a minimum size you choose.

## Mac Health

Mac Health is read-only: it reads macOS counters and never changes a setting. CPU
and memory have trend lines and per-core load; disk lists volumes and drive
health; battery shows charge, health, cycles, condition, temperature and adapter;
network shows counters, addresses and live rates.

<a href="docs/screenshots/cpu.webp"><img src="docs/screenshots/cpu.webp" alt="CPU page with total load, per-core bars and load average" width="270"></a> <a href="docs/screenshots/memory.webp"><img src="docs/screenshots/memory.webp" alt="Memory page with pressure, breakdown and trend" width="270"></a> <a href="docs/screenshots/disk-health.webp"><img src="docs/screenshots/disk-health.webp" alt="Disk page with free space, volumes and SMART health" width="270"></a>

<a href="docs/screenshots/battery.webp"><img src="docs/screenshots/battery.webp" alt="Battery page with charge, health, cycles and temperature" width="270"></a> <a href="docs/screenshots/network.webp"><img src="docs/screenshots/network.webp" alt="Network page with counters, addresses and rates" width="270"></a> <a href="docs/screenshots/activity.webp"><img src="docs/screenshots/activity.webp" alt="Activity page with a persisted seven-day history" width="270"></a>

- Six alert kinds: memory pressure, high CPU, low disk, a large Trash, external
  drives and drive health.
- **Quit Selected Apps** only asks apps to quit and measures the result; it never
  forces a purge or asks for an administrator password.
- Activity history keeps one numeric reading per minute for seven days, shows
  gaps where Purr was not running, and never stores process names.
- An opt-in Accessibility check reports apps that do not respond and tells a slow
  launch apart from a confirmed timeout.

## Security

A read-only security check-up. Purr shows what macOS already protects and links
straight to the System Settings page for anything that is off. It never changes a
setting, needs no administrator password, and is not an antivirus. It runs as part
of every global **Scan** from Overview, with progress shown there; opening
Overview or the Security page starts the check-up when no result is cached or the
cached result is over a minute old. The Overview strip
names the security items that need attention or the checks it could not read, and
links to the full Security page.

<a href="docs/screenshots/security.webp"><img src="docs/screenshots/security.webp" alt="Security page: all protections on, built-in protections grid and network activity" width="100%"></a>

- **Firewall** — on/off, stealth mode, signed-software allowance and per-app allow/block rules.
- **Part of Scan and Overview** — Scan waits for the Security check-up alongside the other modules. Overview shows a Security check-up strip with reading progress, the checks that need attention, any checks it could not read (never an all-clear for those), and a summary with Firewall, FileVault and Gatekeeper at a glance. Opening Overview or Security re-reads a cached check-up after a minute.
- **FileVault, System Integrity Protection and Gatekeeper** — each with a plain explanation.
- **XProtect** — definitions and Remediator versions and when they last updated; flagged after 90 days without an update.
- **Automatic updates** — security responses, macOS updates and App Store updates.
- **Sharing services** — Remote Login, Screen Sharing, File Sharing, Remote Management and AirPlay Receiver.
- **Live network activity** — your apps' listening ports (rated *This Mac only*, *Nearby devices* or *Network*) and active TCP connections, refreshed every 5 seconds while the page is open, with new listeners marked.

Why no virus scanner: macOS already runs XProtect, XProtect Remediator and
Gatekeeper, and real-time file scanning or per-app traffic filtering needs Apple's
Endpoint Security and Network Extension entitlements. Purr reports the built-in
protection honestly instead of adding a second, weaker one. It also does not scan
links for phishing or issue app-signature verdicts; the check-up reports macOS's
own protection state only.

## App Updater

App Updater brings GUI apps, Homebrew packages, and terminal coding tools into
one structured, three-tab native screen (`Apps | Homebrew | CLI Tools`) with live
counts on every tab and channel filter pill:

- **Apps**: Checks Sparkle appcasts, Homebrew Casks, Electron manifests and
  GitHub Releases, and routes App Store / Apple apps to their supported system
  pages. Includes a **Review** sheet, **Skip This Version**, ignore support,
  and confirmed `brew upgrade --cask` upgrades.
- **Homebrew**: Manage Homebrew CLI itself, browse and filter all installed
  packages (**Casks**, **Explicitly Installed Formulae**, and collapsible
  **Dependencies**), group **Outdated Casks** and **Outdated Formulae**
  separately, search and install from the Homebrew catalog, pin/unpin formulae,
  and run maintenance (**Cleanup**, **Autoremove**, **Doctor**).
- **CLI Tools**: Auto-detects standalone coding/terminal agents (`agy`, `codex`,
  `claude`, `opencode`, `gemini`, `cursor-agent`, `aider`, `amp`, `goose`,
  `droid`, `crush`, `qwen`, `bun`, `deno`, `rustup`) and global package managers
  (`npm`, `pnpm`, `uv`, `pipx`) without double-counting Homebrew or npm-managed
  tools. Outdated `npm` packages are detected automatically; standalone agents
  check and update directly when clicked.

| Results | Review |
| :---: | :---: |
| <a href="docs/screenshots/app-updater.webp"><img src="docs/screenshots/app-updater.webp" alt="App Updater results showing checked apps, update status and App Store items" width="420"></a> | <a href="docs/screenshots/app-updater-review.webp"><img src="docs/screenshots/app-updater-review.webp" alt="Review app updates sheet with version details and release notes from a sample feed" width="420"></a> |

- Automatic checks run in the background on launch (when cache is empty), on
  **Check for App Updates**, and during **Global Scan**.
- Every package action runs directly without a shell and requires confirmation.
- Failed updates show full root-cause error lines (such as `Error:` or `curl:`)
  with selectable text instead of truncating mid-URL.

## Settings

Everything here is local and reversible. Options that could get in your way
default to off; the narrow cleanup of verified broken personal LaunchAgents
defaults on and can be turned off.

- A persistent ignore list, live monitoring on/off with a sample interval, and
  seven-day numeric activity history.
- **Clean up broken startup agents automatically** (on by default): during a
  scan, only verified broken personal LaunchAgents directly inside
  `~/Library/LaunchAgents` move to the Trash. The definition is re-verified
  right before it is moved. Active agents, system daemons, ignored items,
  unreadable definitions and programs on disconnected volumes stay untouched.
- Menu bar visibility and CPU percentage, background mode, and Open at Login through
  the supported macOS login-item API.
- Opt-in cleanup and Trash reminders at 3/7/14/30-day intervals, with a 2 GB default.
- Six health alerts (memory pressure, high CPU threshold, low disk, large Trash,
  external drives and drive health), notification and sound choices, and an
  external-drive prompt.
- Light/dark appearance, English/Dutch interface, and an automatic startup update
  check against Purr's Ed25519-signed release feed. A newer release appears in a
  dismissible banner with a verified **Install Update** action; startup checks can
  be turned off in **Settings → Updates**.

## Safety model

- Cleanup scans read metadata — names, sizes, dates. The Security check-up reads macOS protection state and TCP socket metadata. Nothing is uploaded.
- Selections start empty. Every change is shown and confirmed first, except
  verified broken personal LaunchAgents: those move to the Trash automatically
  by default (restorable from the Trash, and the setting can be turned off).
  They are re-verified immediately before the move; active jobs, ambiguous
  definitions and programs on disconnected volumes are never auto-cleaned.
- Ordinary cleanup and app removal use the Trash. Emptying the Trash and Permanent
  Delete are separate confirmed actions.
- Each item is rechecked immediately before acting; changed, missing or out-of-scope
  items are skipped and reported.
- Paths are canonicalised with `realpath` and checked against approved roots.
  Symbolic links are not followed.
- No administrator password is requested, no macOS protection is bypassed, and no
  credentials, keychains or password databases are read.
- Mac Health readings are read-only. Process actions show the process name and
  revalidate its identity immediately before quitting; force quit is separate and
  confirmed.
- App Updater uses a cookie-free ephemeral session, contacts only the feed URL an
  app publishes, and never reads credentials.
- Purr checks its own signed release feed once per launch when one is configured.
  An available update is verified (Ed25519 signature, SHA-256, bundle identity,
  version and code signature) before it can replace the app. You choose whether to
  install it; **Later** dismisses the banner for the rest of that launch.
- The ignore list, history, activity history and settings are stored locally.

## Install

1. Download the latest **`Purr-<version>.dmg`** from
   [Releases](https://github.com/Stijnus/purr/releases/latest).
2. Open it and drag **Purr** into **Applications**.
3. Launch it. The first scan checks this Mac; apart from the default-on automatic cleanup of verified broken personal LaunchAgents, nothing changes until you review and confirm it.

The release build is signed ad hoc, not notarised, so Gatekeeper asks once. If macOS
blocks the app, right-click it → **Open**, or run:

```sh
xattr -dr com.apple.quarantine /Applications/Purr.app
```

macOS ties Full Disk Access to the app's code signature. An ad hoc signature is
unique to each build, so an update can leave the Full Disk Access switch looking
enabled even though macOS is still checking the previous build. If Purr reports a
partial scan while Full Disk Access is already on, remove Purr from the list with
**–**, add the current app again with **+**, then return to Purr. Its scan refreshes
automatically. Releases signed with a Developer ID Application certificate keep the
same permission across updates.

Requires macOS 14 Sonoma or later on Apple silicon.

**Renamed from Fettle in 1.6.0.** Existing Fettle installs update in place and keep
their settings, ignore list, history and health readings. New downloads are called
Purr. See [Renamed from Fettle](#renamed-from-fettle) for the migration details and
[CHANGELOG.md](CHANGELOG.md) for the version history.

## Renamed from Fettle

Fettle became **Purr** in version 1.6.0 (December 2026). The app bundle is now
`Purr.app` (formerly `Fettle.app`), and the icon, menu bar, in-app copy, screenshots
and README use the Purr name. The repository and update feed moved from
`Stijnus/fettle` to `Stijnus/purr`; the old GitHub URLs redirect to the new
repository.

The bundle identifier remains `com.fettle.app`. Keeping it means an update replaces
the existing app in place instead of installing a second copy alongside Fettle, and
the updater's bundle-identity check continues to pass.

On first launch of a renamed build:

- `~/Library/Application Support/Fettle` is moved to
  `~/Library/Application Support/Purr`. Settings, the ignore list, history and
  health readings are kept. If a Purr support folder already exists, migration does
  not overwrite it.
- Preferences stored under `fettle.*` keys are copied to the matching `purr.*` keys
  when the new key is empty. Existing `purr.*` values take priority.
- An installation still named `Fettle.app` is renamed to `Purr.app` after updating.
  In Purr 1.6.2 and later, a helper waits for the updated app to exit, performs the
  rename, and reopens the app from its new path.

To update an existing Fettle installation, use **Check for Updates…** or **Download
& Install** in Settings → Updates. Release archives for 1.6.1 and later contain both
`Purr.app` and a byte-identical, signed compatibility copy named `Fettle.app`, so
updaters from Fettle 1.5.x and Purr 1.6.0 can install the same release. The full
history, including the 1.6.1 update fix and the 1.6.2 relaunch fix, is in
[CHANGELOG.md](CHANGELOG.md).

## Build from source

Open `Purr.xcodeproj` in Xcode, choose the `Purr` scheme and press Run.

From a terminal:

```sh
make          # builds Release and refreshes build/Purr.app
make test     # runs the self-test and integration test
```

`make` runs the same `xcodebuild` invocation:

```sh
xcodebuild -project Purr.xcodeproj -scheme Purr \
  -configuration Release -derivedDataPath .build-release build

open .build-release/Build/Products/Release/Purr.app
```

The built app lands in `build/Purr.app` (ignored by git). Xcode 16 or later is
required; the project is built and tested with Xcode 27.2 on macOS 27.3.

`make` re-signs that local app with the first Developer ID Application or Apple
Development identity in your keychain (or the identity in `SIGN_IDENTITY`). This
keeps its designated requirement stable, so Full Disk Access survives rebuilds.
Without such an identity the app stays ad hoc and the permission must be refreshed.
When launching from Xcode, select your team under Signing & Capabilities for the
same reason.

## Tests

The app contains hidden, non-destructive test modes. They create a disposable home
folder under the system temporary directory and never touch the real user's files.

```sh
build/Purr.app/Contents/MacOS/Purr --self-test
build/Purr.app/Contents/MacOS/Purr --integration-test
```

`--self-test` covers scanners, path safety, change detection, Trash and permanent
delete, symlink handling, download-history preservation, extension parsing,
login-item parsing, power parsing, appcast parsing and version order, updater source
detection, health parsers, alert evaluation, activity-history persistence,
process-safety guards, persistence, localisation, signature verification and
permission reporting. `--integration-test` drives the module models through
scan → select → confirm → act with disposable fixtures, including quitting a
disposable process, Quit Selected Apps, and ejecting a disposable disk image.

`--health-probe` prints a live JSON snapshot of Mac Health without opening a window.
`--ui-preview` renders real window contents to a PNG for development layout review
without Screen Recording permission; the screenshots above are captured with it.
It is not part of the interface.

A JSON copy of the last self-test result is written to the system temporary folder
(`NSTemporaryDirectory()`), or to the path after `--self-test-output`.

## Limitations

See [`FEATURE-MATRIX.md`](FEATURE-MATRIX.md) for the module-by-module matrix and the
exact limits of each macOS interface. The main ones:

- Some macOS data needs Full Disk Access. Purr never requests it automatically and
  reports what it could not read.
- System-managed extensions and login items open System Settings; they cannot be
  toggled by a third-party app.
- Browser add-ons are managed by their browser. Purr opens the browser's extension
  page.
- App Updater can only offer an update when the app publishes a readable Sparkle
  feed. App Store and Apple apps are routed to their supported update pages, and apps
  without a feed are reported as such. Purr never installs an update itself, so a
  vendor installer or store page still has to finish the job.
- macOS has no public API to clear Finder recent items; Purr routes to Finder and
  Desktop & Dock and explains the Apple-menu route.
- Permanent Delete cannot guarantee physical erasure on SSDs, APFS snapshots, backups
  or cloud copies.
- Background item discovery through `sfltool` can be unavailable or slow on some macOS
  builds; user LaunchAgents remain visible.
- The Accessibility responsiveness check is opt-in. Without permission, Purr only
  reports apps that macOS says have not finished launching.
- Quit Selected Apps cannot perform a system-wide purge without administrator rights.
  It quits selected apps instead and measures the memory macOS reports.
- SMART depends on the drive and enclosure. “Health unavailable” is not a health
  verdict; some external drives need a direct connection.
- Network counters are reported since boot and may wrap after very long uptime. Rates
  restart from a fresh baseline after a counter reset or a long pause.
- Open at Login uses the macOS login-item API. Registration and unregistration were
  exercised on this Mac and left no login item behind. A rebuilt or moved app may need
  to be registered again; the exact status is always shown.
- Activity history exists only while Purr is running; it keeps one numeric reading
  per minute for seven days and never stores process names.
- Security is read-only and is not an antivirus: no file scanning, blocking or
  real-time protection. It reads macOS protection state and process/socket
  metadata, and probes sharing ports with local loopback connections. Network
  activity lists only your own apps' sockets; system services are detected by a
  local port check instead.
- Notifications require the user's permission. Purr embeds the URL and pinned public
  key of its Ed25519-signed release feed in Info.plist; the fields in Settings can
  override them.

## Development

<details>
<summary><b>Signed update feed</b></summary>

Every build embeds the published feed URL and its pinned public key in Info.plist.
A release can replace that pinned key:

1. On the release machine, create a signing key once, in a new directory outside the
   checkout:

   ```sh
   umask 077
   openssl rand -out purr-feed.key 32
   ```

   Back up this key securely. Anyone with it can sign updates.
2. Set `PURR_FEED_KEY_FILE` to the key's absolute path for every official
   `make release`. The release script embeds the matching public key before code
   signing and writes `dist/feed.json` for the finished ZIP.
3. Upload `dist/feed.json` alongside the ZIP on the matching stable GitHub release.

For a custom feed or an older build without bundled values, enter the feed URL and
public key in Settings. The feed is a JSON object like:

```json
{
  "version": "1.2",
  "build": "2",
  "url": "https://example.com/Purr.zip",
  "sha256": "…",
  "notes": "What changed",
  "signature": "base64 Ed25519 signature"
}
```

The signature is over the UTF-8 string `version|build|url|sha256` (empty strings where
a field is absent), using an Ed25519 key whose raw 32-byte public key is pinned as
base64 in Info.plist (and editable in Settings). A feed is only offered when that
signature verifies and the version is newer. Purr checks it once at the start of
every launch; **Check for Updates…** remains available for a manual check. A newer
release shows a dismissible update banner and appears in Settings with its release
notes (**What's changed**). **Install Update** downloads the HTTPS ZIP, verifies its
SHA-256 checksum, bundle identifier, version and code signature, swaps the app bundle
atomically and relaunches (falling back to **Open Download Page** when running from a
read-only disk image or non-writable folder). Pass `PURR_RELEASE_NOTES` to
`make release` to populate `"notes"` in `dist/feed.json`.
</details>

<details>
<summary><b>Releasing and notarising</b></summary>

```sh
make release
```

This builds Release, signs the app, and writes to `dist/`:

- `Purr-<version>.dmg` — drag-to-Applications disk image with the Purr volume icon
- `Purr-<version>.zip` — the same app as a zip
- `SHA256SUMS.txt` — checksums for both

The ZIP contains both `Purr.app` and a byte-identical `Fettle.app` copy. Fettle
1.5.x's updater only accepts the old name, while 1.6.0's only accepts the new one.
Keep both roots in release archives so users on either side of the rename can
install the update. Purr 1.6.2 and later locate the bundle by identity; after an
update installed as `Fettle.app`, a helper waits for the app to exit, moves it to
`Purr.app` and reopens it. Version 1.6.1 introduced this rename but could exit
without reopening; 1.6.2 fixes that handoff.

The version comes from `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in the Xcode
project. Bump those first.

**Signing and notarizing.** Official releases require the Apple Developer Program,
a *Developer ID Application* certificate and a stored notary profile.

1. In Xcode → Settings → Accounts → Manage Certificates, create a
   *Developer ID Application* certificate.
2. Store notary credentials once. Use an app-specific password from
   account.apple.com:

   ```sh
   xcrun notarytool store-credentials purr-notary \
     --apple-id <your Apple ID> --team-id <TEAMID> --password <app-specific-password>
   ```

   Or use an App Store Connect API key:

   ```sh
   xcrun notarytool store-credentials purr-notary \
     --key /path/to/AuthKey_KEYID.p8 --key-id <KEYID> --issuer <ISSUER_ID>
   ```

3. Build, sign with the hardened runtime, notarize, staple and verify:

   ```sh
   NOTARY_PROFILE=purr-notary PURR_FEED_KEY_FILE=/secure/path/purr-feed.key make release
   ```

`scripts/release.sh` uses `SIGN_IDENTITY` if set, otherwise the first *Developer
ID Application* certificate in the keychain. Without a Developer ID certificate it
can still make a local ad hoc build, but passing `NOTARY_PROFILE` then fails
rather than silently skipping notarization. An ad hoc build runs only on the Mac
that built it; Gatekeeper blocks it elsewhere until the user right-clicks the app
→ **Open**.

**Publishing on GitHub.**

```sh
git tag v1.3 && git push origin v1.3
gh release create v1.3 dist/Purr-1.3.dmg dist/Purr-1.3.zip dist/SHA256SUMS.txt dist/feed.json \
  --title "Purr 1.3" --generate-notes
```
</details>

## Project layout

```
Purr.xcodeproj/     Xcode project (scheme: Purr)
Purr/
  App/                App entry point, menu bar, commands
  Core/               Models, settings, file safety, localisation
  Scanners/           Disk, maintenance, uninstaller, privacy, health, ...
  Views/              SwiftUI screens
  Support/            Self-test, integration test, probes
  Resources/          Asset catalog and app icon
docs/
  brand/              Logo lockups, README hero, GitHub social preview
  screenshots/        Framed screenshots of every module
scripts/
  make_icon.swift     Draws the app icon (run `make icon`)
  capture_screenshots.sh  Drives --ui-preview to capture the screenshots
  readme_art.py       Frames screenshots and draws the brand assets
  release.sh          Builds the signed app, DMG, zip and checksums (`make release`)
Makefile              make / make test / make art / make clean / make icon / make release
FEATURE-MATRIX.md     Module-by-module implementation and verification matrix
CHANGELOG.md          Release history, starting with the Fettle → Purr rename
```

## License

[MIT](LICENSE) © 2026 Stijnus

<p align="center">
  <sub>Built with SwiftUI and AppKit for Apple silicon. No accounts, no analytics, no installer daemons.</sub>
</p>
