# Changelog

Notable changes to **Purr**, the native macOS care utility formerly called Fettle.
This history starts with the rename in 1.6.0. Each version links to its GitHub
release, where the disk image, update ZIP and signed update feed are published.

## [Unreleased]

## [1.14.0] - 2026-12-29

### Added & Improved

- **Prompt-First Calm Dialog redesign for AI Helper & Folder Organizer**: replaced the noisy multi-color pill bar and auto-expanded JSON wall with a calm, single-accent prompt composer, full-text stacked quick-question rows (zero horizontal clipping), a collapsed single-line privacy disclosure bar expanding to syntax-colored JSON (light & dark mode), unified stage progress and activity logs, and matching calm styling in Folder Organizer's `AIPayloadReviewSheet` and live activity panel.
- **Verified interactive AI follow-up actions across all 14 modules**: AI recommendations and a dedicated **"What would you like to do?"** next-steps bar now bind directly to safe, live `AppModel` actions — including Upgrade via Homebrew…, Update CLI Tool…, Open Update Page / App Store, Move to Trash…, Repair (Trash)…, Quit App…, Disable/Enable Login Item…, Review Uninstall/Reset…, Clear Browser Data…, Free Memory…, Open System Settings, Keep in place (Organizer), Clear erase queue, and Open Module — with guaranteed screen-level and single-item fallbacks even for prose-only explanations. Destructive or state-changing actions always hand off to Purr's native confirmation sheet/alert and never bind to protected, informational, or `keep` items.
- **Roomier AI Helper, Organizer AI Review & Settings windows**: widened `AIHelperSheet` (`680pt` pre-send / `780pt` wide with `680pt` scroll area for explanations & JSON), widened `AIPayloadReviewSheet` (`740pt`), and expanded the Settings window to a resizable `960 × 780` default (`920 × 740` minimum) so less scrolling is needed.
- **Full English & Dutch (`nl`) localizations & self-test coverage**: added EN/NL strings for all new prompt-first UI and follow-up action labels, and extended `--self-test` to verify recommendation `target` parsing, safe module action binding, prose-only follow-up actions, and protected-item refusal.

## [1.13.0] - 2026-12-28

### Added

- **Native Homebrew screen in App Updater (`Apps | Homebrew | CLI Tools`)**: manages Homebrew CLI itself, formulae, and casks directly without a shell — including `brew update`, single/batch/all upgrades, catalog search and install (with popular CLI tools & Mac apps split into separate cards), reinstall, uninstall, formula pin/unpin, `brew cleanup`, `brew autoremove`, and `brew doctor` diagnostics. Automatically groups **Outdated Casks (Apps)** vs **Outdated Formulae (CLI)**, separates **Casks**, **Explicitly Installed Formulae**, and collapsible **Dependencies**, and surfaces a compact **Homebrew Maintenance** strip.
- **Native CLI Tools updater**: auto-detects standalone CLI coding/terminal agents (`agy`, `codex`, `claude`, `opencode`, `gemini`, `cursor-agent`, `aider`, `amp`, `goose`, `droid`, `crush`, `qwen`, `bun`, `deno`, `rustup`) and global package managers (`npm`, `pnpm`, `uv`, `pipx`) using an enriched GUI-safe `PATH` without double-counting Homebrew or npm-managed binaries. Checks `npm outdated -g --json` automatically (handling npm's exit-code-1 convention), supports single/batch/all updates, uninstall, Reveal in Finder, Copy Command, and collapses up-to-date global packages when updates exist.
- **Unified Overview Updates strip & auto-scanning**: added `UpdatesOverviewStrip` inside the Overview snapshot block matching `Mac Health` and `Security check-up`, with clickable **Apps**, **Homebrew**, and **CLI Tools** counters. Background Homebrew & CLI Tool scans run automatically on launch (when cache is empty), on **Check for App Updates**, and during **Global Scan**, with deduplicated Overview counts, breakdown notes (`1 app · 13 brew · 6 CLI`), and expanded Overview global search that jumps straight to the matching tab.
- **Full Dutch (`nl`) localization & regression tests**: added 118 Dutch translations across the new Homebrew, CLI Tools, and Overview strings, plus unit tests covering Homebrew/CLI JSON parsers, banner stripping, pinned casks, `darwin` GitHub assets, SSL error summarization, version ordering, and deduplicated update counts.

### Fixed

- **App Update & Homebrew detail sheet footer truncation**: moved secondary actions (`Reveal in Finder`, `Copy Update Page`, `Copy Feed URL`, `Skip This Version`, `Add to Ignore List`, etc.) into a single-line **`More`** menu with `.fixedSize()` primary buttons and wider sheets so Dutch and English labels never wrap or truncate. Also hides redundant `Update page` rows when identical to `Update feed`.
- **Homebrew error truncation**: replaced the 240-character error cutoff with smart `HomebrewScanner.summarizeOutput` that prioritizes `Error:` and `curl:` root-cause lines (e.g. `curl: (60) SSL:`) and made `OutcomeSheet` item messages selectable and multi-line.
- **GitHub Releases rejecting `darwin` macOS assets**: fixed `parseGitHubReleaseJSON` matching `"win"` inside `"darwin"`, which had silently dropped macOS `.dmg`/`.zip` downloads with `darwin` in their filenames.
- **Homebrew cask metadata, pinned casks, upgrade verification & cross-tab sync**: fetches cask metadata (`homepage`, `auto_updates`) via `brew info --cask --installed --json=v2`, skips `formulae.brew.sh` URLs for third-party tap casks, parses `pinned` on casks, prevents downgrade false positives, strips leading non-JSON Homebrew banner lines, passes `HOMEBREW_NO_ENV_HINTS=1`, detects exit-0 `"Not upgrading"` / `"already installed"` output, verifies live disk versions after upgrades, syncs **Apps** and **Homebrew** caches after actions, and disables dead cancel buttons during active `brew` mutations.
- **Sparkle & bottom selection bar polish**: trims whitespace on XML `<enclosure url="...">` attributes, aligns **Upgrade X via Homebrew** cleanly inside `.bottomBarSurface()`, and omits `· 0 bytes` in `SelectionBar` for non-byte selections (`showBytes: false`).

## [1.12.0] - 2026-12-28

### Added

- **Unused coding project files scanner in Disk Cleanup (Cleanup + new Projects tab)**: recursively scans your coding folders (`~/Developer`, `~/Projects`, `~/Code`, `~/Repos`, `~/workspace`, `~/Work`, `~/GitHub`, `~/src`, `~/Documents`, `~/Desktop`, or any chosen folder) up to 6 levels deep for heavy regenerable dependency and build-cache directories (`node_modules`, `.next`, `.nuxt`, `.svelte-kit`, `.turbo`, `.parcel-cache`, `.angular`, Rust/Maven `target`, Swift `.build`, Xcode `DerivedData`, CocoaPods `Pods`, `Carthage`, Python `.venv`/`venv`/`__pycache__`, `.gradle`, `.dart_tool`, PHP Composer `vendor`) strictly corroborated by their project manifest/marker.
- **Project inactivity detection & instant filtering**: estimates each project's last active date from Git refs/index and non-artifact project files so inactive projects (`30+ days`, `14+ days`, `3+ months`, `6+ months`, or `All projects`) can be sorted by size or inactivity and safely moved to the Trash with rebuild hints (`npm install`, `cargo build`, `swift build`, `pod install`, `uv sync`, etc.). Standard Cleanup scans also flag unused project folders inactive 30+ days (≥ 10 MB) under **Unused project files**.
- **Dedicated `ActionScope.projectArtifact` safety boundary & AI Helper support**: `FileSafety` re-verifies on disk right before moving to Trash that each target is a genuine regenerable project artifact directory and hasn't changed since scan (blocking source files, documents, and project roots). AI Helper in Disk Cleanup → Projects includes project inactivity metadata and tailored prompts, with full Dutch and English localization.

## [1.11.2] - 2026-12-28

### Added & Improved

- **Recursive multi-level subfolder scanning in Folder Organizer (Offline Rules & AI Structure)**: replaced the 1-level scan limit with breadth-first recursive scanning up to a configurable depth (`1`, `2`, `3`, or `Up to 6 levels`), added `Include subfolders` + depth controls directly inside **AI Structure** (and Offline Rules), added a clickable subfolder status pill and 1-click **Scan Subfolders** call-to-action for folders with only subfolders at the top level, and protected nested Git repos, app bundles, Python `pyvenv.cfg` virtualenvs, and dependency folders (`node_modules`, `DerivedData`, `Pods`, `__pycache__`, `Carthage`) at every depth.
- **Subfolder tree awareness in AI Structure & AI Helper**: AI Structure manifests now include `includeSubfolders`, `maxScannedDepth`, nested relative paths, and per-folder `subfolderStructure` summaries (with sensitive nested folder names and their files excluded from cloud payloads by default). AI Helper contexts for both **Folder Organizer** and **Disk Space Map** (full map and single-folder explainers) now include sanitized multi-level subfolder hierarchies so AI analysis covers nested folders cleanly.

## [1.11.1] - 2026-12-24

### Fixed & Hardened

- **AI Helper username redaction & sensitive parent folders**: fixed `AIHelperPrivacy.sanitizePath` so masking a sensitive filename never re-expands `~/` back into `/Users/<username>` via `URL(fileURLWithPath:)`, and now masks sensitive parent folder segments (`[redacted-sensitive-folder]`) as well.
- **Eliminated main-thread Keychain IPC on SwiftUI redraws**: UI views, badges, and payload previews now use Keychain-free `aiEndpointConfiguration` and cached attribute-only `hasKey` checks (`kSecReturnAttributes`), loading the secret key only at request transmission time. Also refreshes open AI Helper and Organizer sheets immediately when an API key is saved or removed in Settings.
- **AI Helper & Organizer reliability**: fixed `OrganizerSafety.sanitizeDisplayText` deleting newlines/tabs before spacing words; guarded `JSONSerialization` against non-finite (`NaN`/`Infinity`) metrics in Mac Health context; cancelled active AI Helper streams when dismissed via Escape/swipe; fixed live English ↔ Dutch switching on privacy guarantee pills; surfaced HTTP 401/403/429 errors in `Fetch Models`; added `json_object` fallback retry, higher `testConnection` token budget for reasoning models, and resilient verdict/action/risk synonym parsing; serialized preview JSON without escaped slashes (`~/...`).
- **Richer screen context, expanded per-item triggers & UI polish**: Disk Cleanup AI Helper now respects Large Files filters and Disk Space Map subfolder drill-down; App Updater context includes failed feeds, skipped versions, and channel counts; Optimize includes user cache-reset tasks; Folder Organizer includes sample moves/duplicates; added per-item **Explain with AI** buttons/context menus in Optimize checks/agents/cache resets, App Updater rows & detail sheet, Disk Space Map inspector, and Organizer move rows; fixed Dutch header/checkbox overflows, error banner placement and headline, live streaming counters, sheet Light/Dark appearance, `Copy JSON` reset/post-run copy, and clean follow-up resets.

## [1.11.0] - 2026-12-24

### Added

- **Read-only AI Helper across all 14 screens (`⌘⇧E`)**: opt-in global **AI Helper** button in the top bar (plus per-item **Explain with AI** actions in scan result rows, detail sheets, Login Items, Extensions, Uninstaller, Security checks/local listeners, and Permanent Delete). Builds a compact, privacy-sanitized JSON summary of the current screen or selected item — stripping the macOS username (`~/`), masking sensitive filenames, and never sending file contents, browser URLs/cookies/passwords, or remote IP addresses — shows the exact JSON with a plain-language explanation before sending, streams live progress, and returns structured Dutch or English verdicts, recommendations, and cautions without ever modifying, deleting, or moving anything automatically.
- **Live AI streaming, activity trace & "Why JSON?" review in Folder Organizer**: streams OpenAI-compatible Server-Sent Events (`stream: true`, with automatic fallback if a provider rejects optional parameters), displays a live 4-stage progress and payload activity panel (endpoint, bytes sent/received, elapsed time, and full post-run payload inspection), and explains why structured JSON metadata is sent instead of raw files. DeepSeek preset (`deepseek-flash`) disables slow reasoning mode by default for ~5× faster planning.
- **Large-file duplicate & repeated-download isolation in Folder Organizer**: extends exact SHA-256 duplicate detection up to 4 GB using a fast 128 KB head+tail pre-check for files over 32 MB, detects numbered/repeated downloads (`Claude (1)/(2)/(3).dmg`, `download 1/2`, `-copy`/`kopie`), annotates duplicates in the AI manifest and preview rows, and isolates them into `Duplicates` and `Duplicates/Repeated Downloads` (toggleable in Settings, on by default).
- **Security Policy**: added `SECURITY.md` documenting supported versions, private vulnerability reporting, and Purr's security boundaries.

### Fixed & Hardened

- **AI Assistant transport, credential & consent hardening**: blocks all HTTP redirects (`URLSessionTaskDelegate`), enforces TLS 1.2+, disables cookies/caches/credential storage on ephemeral sessions invalidated after each call, caps wire/decoded/error response sizes, rejects embedded URL credentials/query strings/fragments, pins DeepSeek to `api.deepseek.com`, stores custom Keychain API keys per host (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, non-synced), redacts API keys from error messages, excludes sensitive filenames (`.pem`, `.key`, `.p12`, `.kdbx`, `.env`, `id_rsa`, `credentials`, etc.) from cloud payloads by default, and enforces exact-payload consent integrity by sending the verbatim approved preview snapshot.
- **Organizer path, Unicode & Undo safety**: keeps Offline and AI plans separate when switching tabs; blocks Unicode BiDi override characters (`U+202E`, etc.), bundle-named destination folders (`.app`/`.pkg`), extensionless renames adding file extensions, and destinations inside symlinks, ignored folders, Git repositories, or protected bundles; excludes protected projects from `existingSubfolders`; and verifies live `movedFingerprint` before reverting files during Undo.
- **Repository security**: hardened `.github/workflows/claude.yml` (collaborator check before starting macOS runner, `permissions: {}`, SHA-pinned actions) and expanded `.gitignore` for QA runs, signing keys, and secrets.

## [1.10.0] - 2026-12-24

### Added

- **Two-Layer Folder Organizer (Offline Rules + Opt-in AI with Preview & Undo)**: new **Organizer** tool under Tools (`⌘⇧G`) for explicitly chosen user folders (such as `~/Downloads` or `~/Desktop`, with quick presets and drag-and-drop). Layer 1 runs 100% offline with Smart Tidy, By File Type (optional `YYYY-MM` split), By Date, and exact SHA-256 duplicate isolation while protecting system folders, `~/Library`, app bundles, symlinks, ignored paths and Git repositories. Layer 2 adds strictly opt-in AI structuring in **Settings → AI Assistant** (off by default) supporting BYOK **DeepSeek** (`deepseek-flash` / DeepSeek-V4.1-Flash-1214) stored in macOS Keychain, **Local Ollama**, **Local LM Studio**, and custom OpenAI-compatible endpoints — sending metadata only (never file contents or home paths), showing an exact JSON payload review sheet before any cloud request, validating every AI suggestion locally in Swift, and logging every applied batch to a persistent **Undo History** for one-click reversal and empty-folder cleanup.

### Fixed

- **Electron App Updater arch-suffixed manifests & loopback placeholders**: `UpdaterScanner` now falls back to architecture-suffixed macOS manifests (such as `latest-arm64-mac.yml` / `latest-x64-mac.yml`) when `<channel>-mac.yml` returns HTTP 404, reads absolute download URLs from `files[].url`, and classifies loopback placeholder URLs (`localhost`, `127.0.0.1`, `::1`) as private in-app updaters instead of connection errors.

## [1.9.1] - 2026-12-24

### Added

- **Persistent scan results & multi-root Disk Space Map cache**: Purr now saves Disk Space Maps (up to 6 mapped roots such as Home, Downloads, Library or custom folders for 14 days) and module scan results (Disk Cleanup, Large Files, Maintenance, Privacy, Uninstaller, App Updater, Extensions and Login Items for 7 days) locally under `~/Library/Application Support/Purr/scan-cache/`, restoring them immediately on launch and keeping Cleanup, Large Files and Space Maps independent when switching tabs.
- **Instant Large Files filtering**: switching Type, Age or Sort in Large Files now filters and sorts the cached scan results instantaneously without re-walking disk; removing an item also prunes it across all cached Space Maps and mode reports while `FileSafety.validate` continues to verify live file fingerprints before any destructive action.

### Fixed

- **Update check CDN freshness**: Purr's release feed check now appends a cache-busting query parameter and `Cache-Control: no-cache` header so newly published GitHub releases appear immediately without waiting for CDN redirect expiry.
- **Extensions browser launcher**: fixed opening extension management pages for Brave, Arc, Vivaldi, Chrome Beta/Canary and Zen Browser.

## [1.9.0] - 2026-12-24

### Added

- **Developer & AI Clutter + Old Installers in Disk Cleanup**: safe user-space detection of Xcode DerivedData/Archives/DeviceSupport/CoreSimulator, Homebrew, npm/pnpm/yarn, Cargo, Gradle, Maven, pip/uv, CocoaPods, Playwright, Ollama/Hugging Face/LM Studio local models and caches, Claude/Codex CLI caches, and old `.dmg`/`.pkg` installers (> 7 days in Downloads/Desktop), plus friendly app names, icons and regrowth explanations for caches.
- **Interactive Disk Space Map**: visual Sunburst and Treemap storage explorer inside Disk Cleanup with breadcrumb drill-down, Quick Look preview, Reveal in Finder and guarded Move to Trash.
- **Large Files overhaul**: sorts before capping at the top 500 matches, adds file-type/age/sort filters, opt-in `~/Library` inclusion (with protected folders guarded), Quick Look previews, and **Move to Drive…** (copy + size verification + Trash original).
- **APFS purgeable space breakdown**: surfaces truly free vs. macOS purgeable space in Disk Cleanup, Mac Health Disk and Optimize.
- **Uninstaller overhaul, App Reset & Sentinel Trash Watcher**: one-level subfolder app discovery, concurrent sizing without serial `du`, pure Swift Mach-O architecture detection (Apple Silicon / Universal / Intel Rosetta), last-used date, Homebrew Caskroom detection, sort/filter toolbar, drag-and-drop `.app` inspection, **App Reset** (Trash support files while keeping `.app`), optional corroborated plain-name associations (unchecked by default), and opt-in **Sentinel** monitoring of `~/.Trash` for newly trashed apps with leftover support files.
- **Multi-channel App Updater & Skip Version**: adds Homebrew Casks (`brew outdated --cask --greedy --json=v2` + confirmed `brew upgrade --cask` without sudo), Electron (`app-update.yml` / `latest-mac.yml`) and GitHub Releases alongside Sparkle, App Store and Software Update, plus channel filtering and per-version **Skip This Version** / Unskip.
- **Expanded Browsers & TCC Permissions**: adds Brave, Arc, Vivaldi, Chrome Beta/Canary, Firefox Developer Edition, Zen Browser and Orion to Privacy and Extensions, plus a **macOS Privacy Permissions (TCC)** quick-links card in Privacy.
- **Deeper Security Check-up**: adds Lock Screen password-after-sleep, Lockdown Mode, user LaunchAgent code-signature audit, cross-scan new LaunchAgent persistence detection, process app icons, and opt-in cached reverse-DNS hostname lookup in Connections.
- **Customizable Menu Bar, Interactive Charts, JSONL Activity History & CSV Export**: choose and reorder live Menu Bar indicators (CPU, RAM, GPU, Disk free, Network, Battery), macOS 26+ Menu Bar visibility guidance, hover scrubbing tooltips on Mac Health charts, append-only `health-history.jsonl` with automatic migration, and CSV export for Activity and Cleanup history.
- **Unified Permissions Readiness, Xcode String Catalog & Homebrew Cask**: new Settings → Permissions readiness tab, migration of all 2,100+ English/Dutch strings into `Purr/Resources/Localizable.xcstrings`, and `Casks/purr.rb` + automatic `dist/purr.rb` generation in `scripts/release.sh`.

### Fixed

- **Root/system process visibility in Mac Health & Optimize**: `HealthSampler` now reads non-user system processes (`WindowServer`, `mds_stores`, `backupd`, `kernel_task`) read-only (`canManage = false`), fixing Optimize's Spotlight/Time Machine indexer detection and making Top CPU/Memory truthful.
- **Global Scan duplicate I/O**: `Optimize` now reuses Disk Cleanup, Maintenance and Login Items results during Global Scan instead of rescanning caches, logs and LaunchAgents from scratch.
- **Maintenance & Optimize coverage**: deepened broken-alias traversal (depth 6, skipping heavy build/VCS folders), added explicit 2,000-file log cap messaging in Disk Cleanup, and added non-admin user Launch Services (`lsregister`) and user font cache (`atsutil`) refresh tasks in Optimize.

## [1.8.0] - 2026-12-24

### Added

- **Apple Silicon GPU monitoring**: live, read-only GPU telemetry via native
  IOKit (`IOAccelerator`) and Metal — device utilization, renderer and tiler
  pipeline utilization, in-use and allocated unified GPU memory, core count,
  recommended max working set, and GPU recovery count (with discrete VRAM
  fallback where applicable).
- **Mac Health → GPU tab**: dedicated GPU view with live utilization chart,
  graphics pipelines and GPU memory bars, and hardware details, plus a GPU
  metric card and sparkline on Mac Health Overview.
- **Activity History, Overview & Menu Bar**: optional `gpuPercent` recorded in
  local numeric Activity History (backwards-compatible with existing logs),
  GPU selectable in the Activity chart and table, live GPU metric in the
  Overview health strip, and a GPU status row in the Menu Bar popover, with
  full English and Dutch localization.

## [1.7.0] - 2026-12-24

### Fixed

- **Safety & path guards**: enforced the Ignore List in Permanent Delete and
  blocked deleting parent folders that contain ignored descendants; made
  `FileSafety` path checks case-insensitive on APFS.
- **Data accuracy across modules**: deduplicated overlapping browser caches in
  Overview's removable total; fixed Apple Silicon battery temperature reading
  via `ioreg -rln AppleSmartBattery`; prevented unwarmed `0%` CPU / `0 KB/s`
  network readings from entering Activity History; displayed `—` instead of
  `0 KB` for unreadable Trash and mid-scan/unreadable Login Items; stopped
  treating missing `~/Library/Logs` as a permission error; stopped Maintenance
  from flagging valid `SMAppService` `BundleProgram` LaunchAgents or
  double-counting informational unmounted-volume links.
- **Scanners & system actions**: fixed Safari `pluginkit` extension name parsing
  and Chromium `Secure Preferences` reading; fixed failed LaunchAgent toggles
  being reported as `Completed`; fixed the `Open Energy Saver` Settings URL and
  browser internal-URL fallback; fixed `AppModel.applyAppearance()` crashing
  when `NSApp` is unavailable and a re-entrant `HealthModel.refreshNow` loop;
  preserved update feed metadata on download/install errors so users can retry.
- **UI, appearance & localization**: applied explicit Light/Dark appearance
  across Settings and Mac Health sheets; improved Light-mode amber pill contrast;
  fixed Overview health strip truncation, Menu Bar CPU clipping, Sleep & Power
  duplicate disclaimer and label truncation, Settings field labels and disabled
  dependent controls, Help sheet sizing, chart Y-axis units/formatting, empty
  states in App Updater and Uninstaller, and Dutch translations across all views.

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

[1.14.0]: https://github.com/Stijnus/purr/releases/tag/v1.14.0
[1.13.0]: https://github.com/Stijnus/purr/releases/tag/v1.13.0
[1.12.0]: https://github.com/Stijnus/purr/releases/tag/v1.12.0
[1.11.2]: https://github.com/Stijnus/purr/releases/tag/v1.11.2
[1.11.1]: https://github.com/Stijnus/purr/releases/tag/v1.11.1
[1.11.0]: https://github.com/Stijnus/purr/releases/tag/v1.11.0
[1.10.0]: https://github.com/Stijnus/purr/releases/tag/v1.10.0
[1.9.1]: https://github.com/Stijnus/purr/releases/tag/v1.9.1
[1.9.0]: https://github.com/Stijnus/purr/releases/tag/v1.9.0
[1.8.0]: https://github.com/Stijnus/purr/releases/tag/v1.8.0
[1.7.0]: https://github.com/Stijnus/purr/releases/tag/v1.7.0
[1.6.9]: https://github.com/Stijnus/purr/releases/tag/v1.6.9
[1.6.8]: https://github.com/Stijnus/purr/releases/tag/v1.6.8
[1.6.7]: https://github.com/Stijnus/purr/releases/tag/v1.6.7
[1.6.6]: https://github.com/Stijnus/purr/releases/tag/v1.6.6
[1.6.5]: https://github.com/Stijnus/purr/releases/tag/v1.6.5
[1.6.4]: https://github.com/Stijnus/purr/releases/tag/v1.6.4
[1.6.3]: https://github.com/Stijnus/purr/releases/tag/v1.6.3
[1.6.2]: https://github.com/Stijnus/purr/releases/tag/v1.6.2
[1.6.1]: https://github.com/Stijnus/purr/releases/tag/v1.6.1
[1.6.0]: https://github.com/Stijnus/purr/releases/tag/v1.6.0
