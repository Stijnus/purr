import Foundation
import SwiftUI
import AppKit

@MainActor
final class UpdaterModel: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable, Sendable {
        case apps
        case homebrew
        case cliTools

        var id: String { rawValue }
    }

    let settings: AppSettings
    let ignoreList: IgnoreListStore
    let history: HistoryStore
    private let cacheStore: ScanCacheStore

    @Published var mode: Mode = .apps
    @Published var records: [AppUpdateRecord] = []
    @Published var skipped: [SkippedItem] = []
    @Published var notes: [String] = []
    @Published var isScanning = false
    @Published var isOpening = false
    @Published var isUpgrading = false
    @Published var progress: Double = 0
    @Published var phase: String = ""
    @Published var sourceFilter: AppUpdateSource? = nil
    @Published var selectedIDs: Set<String> = []
    @Published var showReview = false
    @Published var reviewRecords: [AppUpdateRecord] = []
    @Published var reviewIDs: Set<String> = []
    @Published var pendingBrewUpgrade: [AppUpdateRecord]? = nil
    @Published var outcome: OperationOutcome?
    @Published var toast: String?
    @Published var lastScan: Date?
    @Published var errorMessage: String?

    // MARK: Homebrew state

    @Published var homebrewSubTab: HomebrewSubTab = .updates
    @Published var homebrewInstalledFilter: HomebrewInstalledFilter = .all
    @Published var homebrewSearchScope: HomebrewSearchScope = .all
    @Published var homebrewSearchQuery: String = ""
    @Published var homebrewSearchResults: [HomebrewPackage] = []
    @Published var isSearchingHomebrew = false
    @Published var hasSearchedHomebrew = false
    @Published var homebrewSnapshot: HomebrewSnapshot? = nil
    @Published var isScanningHomebrew = false
    @Published var homebrewProgress: Double = 0
    @Published var homebrewPhase: String = ""
    @Published var isBrewBusy = false
    @Published var brewActionPhase: String = ""
    @Published var selectedBrewIDs: Set<String> = []
    @Published var pendingBrewAction: HomebrewPendingAction? = nil
    @Published var brewDiagnostics: HomebrewDiagnosticsReport? = nil

    // MARK: CLI Tools state

    @Published var cliToolsSnapshot: CLIToolsSnapshot? = nil
    @Published var cliToolFilter: CLIToolFilter = .all
    @Published var isScanningCLITools = false
    @Published var cliToolsProgress: Double = 0
    @Published var cliToolsPhase: String = ""
    @Published var isCLIBusy = false
    @Published var cliActionPhase: String = ""
    @Published var selectedCLIIDs: Set<String> = []
    @Published var pendingCLIAction: CLIPendingAction? = nil

    private var scanTask: Task<Void, Never>?
    private var cancelFlag = CancelFlag()
    private var brewScanTask: Task<Void, Never>?
    private var brewCancelFlag = CancelFlag()
    private var brewSearchTask: Task<Void, Never>?
    private var brewSearchCancelFlag = CancelFlag()
    private var cliScanTask: Task<Void, Never>?
    private var cliCancelFlag = CancelFlag()
    private var toastTask: Task<Void, Never>?

    init(
        settings: AppSettings,
        ignoreList: IgnoreListStore,
        history: HistoryStore,
        cacheStore: ScanCacheStore = .shared
    ) {
        self.settings = settings
        self.ignoreList = ignoreList
        self.history = history
        self.cacheStore = cacheStore
        restoreFromCache()
    }

    private func restoreFromCache() {
        guard let cached = cacheStore.load(CachedUpdaterScan.self, for: .updater),
              cached.scannedAt >= Date().addingTimeInterval(-ScanCacheStore.defaultMaxAge) else {
            return
        }
        records = cached.records.compactMap { record in
            guard FileManager.default.fileExists(atPath: record.bundleURL.path) else { return nil }
            var copy = record
            copy.isRunning = SystemActions.isRunning(appAt: record.bundleURL) || SystemActions.isRunning(bundleID: record.bundleID)
            if let info = FileSafety.appBundleInfo(at: record.bundleURL) {
                if !info.version.isEmpty && info.version != "—" {
                    copy.currentVersion = info.version
                }
                if let bundle = Bundle(url: record.bundleURL),
                   let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
                   !build.isEmpty {
                    copy.currentBuild = build
                }
                if copy.status == .available && !copy.hasNewerVersion {
                    copy.status = .upToDate
                }
            }
            return copy
        }
        skipped = cached.skipped
        notes = cached.notes
        lastScan = cached.scannedAt
        homebrewSnapshot = cached.homebrew
        cliToolsSnapshot = cached.cliTools
    }

    func persistCache() {
        let scannedAt = lastScan ?? homebrewSnapshot?.scannedAt ?? cliToolsSnapshot?.scannedAt ?? Date()
        guard lastScan != nil || homebrewSnapshot != nil || cliToolsSnapshot != nil else { return }
        cacheStore.save(
            CachedUpdaterScan(
                records: records,
                skipped: skipped,
                notes: notes,
                scannedAt: scannedAt,
                homebrew: homebrewSnapshot,
                cliTools: cliToolsSnapshot
            ),
            for: .updater
        )
    }

    func clearCachedResults() {
        records = []
        skipped = []
        notes = []
        selectedIDs.removeAll()
        lastScan = nil
        homebrewSnapshot = nil
        selectedBrewIDs.removeAll()
        homebrewSearchResults = []
        hasSearchedHomebrew = false
        cliToolsSnapshot = nil
        selectedCLIIDs.removeAll()
    }

    // MARK: Counts and filters

    func isSkippedVersion(_ record: AppUpdateRecord) -> Bool {
        guard record.status == .available, let latest = record.latestVersion, !latest.isEmpty else { return false }
        return settings.skippedAppVersions[record.bundleID] == latest
    }

    var availableRecords: [AppUpdateRecord] {
        records.filter { $0.status == .available && !isSkippedVersion($0) }
    }

    var skippedVersionRecords: [AppUpdateRecord] {
        records.filter { isSkippedVersion($0) }
    }

    var appStoreRecords: [AppUpdateRecord] {
        records.filter { $0.status == .appStore }
    }

    var appleRecords: [AppUpdateRecord] {
        records.filter { $0.status == .appleSoftwareUpdate }
    }

    var upToDateRecords: [AppUpdateRecord] {
        records.filter { $0.status == .upToDate }
    }

    var otherRecords: [AppUpdateRecord] {
        records.filter { [.noChannel, .failed, .incompatible].contains($0.status) }
    }

    var selectedRecords: [AppUpdateRecord] {
        availableRecords.filter { selectedIDs.contains($0.id) }
    }

    var selectedBytes: Int64 {
        selectedRecords.reduce(0) { $0 + ($1.updateSize ?? 0) }
    }

    func isActionable(_ record: AppUpdateRecord) -> Bool {
        record.status.isActionable
    }

    // MARK: Skip version

    func skipVersion(_ record: AppUpdateRecord) {
        guard let latest = record.latestVersion, !latest.isEmpty else { return }
        var map = settings.skippedAppVersions
        map[record.bundleID] = latest
        settings.skippedAppVersions = map
        selectedIDs.remove(record.id)
        reviewRecords.removeAll { $0.id == record.id }
        reviewIDs.remove(record.id)
        if reviewRecords.isEmpty { showReview = false }
        toast(L("Skipped %@ %@", record.appName, latest))
    }

    func unskipVersion(_ record: AppUpdateRecord) {
        var map = settings.skippedAppVersions
        map.removeValue(forKey: record.bundleID)
        settings.skippedAppVersions = map
        toast(L("Restored %@ update", record.appName))
    }

    func clearSkippedVersions() {
        settings.skippedAppVersions = [:]
        toast(L("Cleared skipped versions"))
    }

    // MARK: Scan

    func startScan() {
        scanTask?.cancel()
        scanTask = Task { await runScan() }
    }

    func runScan() async {
        cancelFlag.cancel()
        let flag = CancelFlag()
        cancelFlag = flag
        isScanning = true
        isOpening = false
        progress = 0
        phase = L("Preparing…")
        errorMessage = nil
        showReview = false
        reviewRecords = []
        reviewIDs = []

        if isBrewInstalled && !isScanningHomebrew && !isBrewBusy {
            startHomebrewScan()
        }
        if !isScanningCLITools && !isCLIBusy {
            startCLIToolsScan()
        }

        let extraFolders = settings.extraAppFolders
        let ignore = ignoreList.paths
        let relay = ScanProgressRelay { update in
            Task { @MainActor in
                guard self.cancelFlag === flag, !flag.isCancelled, self.isScanning else { return }
                self.progress = max(0.01, min(0.99, update.fraction))
                self.phase = update.message
            }
        }
        let result = await Task.detached(priority: .userInitiated) {
            await UpdaterScanner.scan(
                extraFolders: extraFolders,
                ignoreList: ignore,
                progress: { relay.send($0) },
                cancelled: { flag.isCancelled }
            )
        }.value

        guard flag === cancelFlag else { return }
        guard !flag.isCancelled else {
            isScanning = false
            progress = 0
            phase = L("Scan cancelled")
            toast(L("Scan cancelled"))
            return
        }

        records = result.records
        skipped = result.skipped
        notes = result.notes
        isScanning = false
        progress = 1
        phase = L("Scan complete")
        lastScan = Date()
        settings.lastAppUpdateCheck = Date()
        settings.lastScan = Date()
        selectedIDs = selectedIDs.intersection(Set(availableRecords.map { $0.id }))
        persistCache()
        if records.isEmpty, let error = errorMessage {
            toast(error)
        } else if availableRecords.isEmpty && !records.isEmpty {
            toast(L("No app updates were reported."))
        } else if !availableRecords.isEmpty {
            toast(availableRecords.count == 1
                ? L("1 app update is ready to review.")
                : L("%d app updates are ready to review.", availableRecords.count))
        }
    }

    func cancel() {
        guard isScanning else { return }
        cancelFlag.cancel()
        scanTask?.cancel()
        isScanning = false
        progress = 0
        phase = L("Scan cancelled")
        toast(L("Scan cancelled"))
    }

    func autoCheckIfNeeded() async {
        guard settings.autoCheckAppUpdates, !isScanning else { return }
        if let last = settings.lastAppUpdateCheck, Date().timeIntervalSince(last) < 86_400 {
            if isBrewInstalled && homebrewSnapshot == nil && !isScanningHomebrew && !isBrewBusy {
                startHomebrewScan()
            }
            if cliToolsSnapshot == nil && !isScanningCLITools && !isCLIBusy {
                startCLIToolsScan()
            }
            return
        }
        await runScan()
    }

    // MARK: Homebrew Cask upgrade

    func requestHomebrewUpgrade(_ targets: [AppUpdateRecord]) {
        let eligible = targets.filter { $0.canUpgradeWithHomebrew }
        guard !eligible.isEmpty else {
            toast(L("Homebrew is not available for the selected apps."))
            return
        }
        pendingBrewUpgrade = eligible
    }

    func performHomebrewUpgrade(_ targets: [AppUpdateRecord]) {
        guard !isUpgrading, !isBrewBusy, let brew = HomebrewScanner.resolvedBrewPath() else { return }
        pendingBrewUpgrade = nil
        isUpgrading = true
        let eligible = targets.filter { $0.homebrewCaskToken != nil }
        Task {
            let started = Date()
            let results = await Task.detached(priority: .userInitiated) { () -> [ItemResult] in
                var out: [ItemResult] = []
                for record in eligible {
                    guard let token = record.homebrewCaskToken else { continue }
                    guard HomebrewScanner.isValidPackageToken(token) else {
                        out.append(ItemResult(
                            path: record.bundleURL.path,
                            name: record.appName,
                            category: .app,
                            success: false,
                            skipped: false,
                            message: L("Invalid Homebrew cask token."),
                            bytes: 0
                        ))
                        continue
                    }
                    let run = Shell.run(brew, ["upgrade", "--cask", token], timeout: 360, extraEnvironment: HomebrewScanner.brewEnv)
                    let skippedByBrew = run.succeeded && HomebrewScanner.upgradeOutputSkipped(run)
                    let msg: String
                    if skippedByBrew {
                        msg = HomebrewScanner.summarizeOutput(run, fallback: L("Homebrew skipped upgrading %@.", token))
                    } else if run.succeeded {
                        msg = L("Upgraded via `brew upgrade --cask %@`.", token)
                    } else {
                        msg = HomebrewScanner.summarizeOutput(run, fallback: L("Homebrew upgrade exited with code %d.", run.status))
                    }
                    out.append(ItemResult(
                        path: record.bundleURL.path,
                        name: record.appName,
                        category: .app,
                        success: run.succeeded && !skippedByBrew,
                        skipped: skippedByBrew,
                        message: msg,
                        bytes: 0
                    ))
                }
                return out
            }.value

            isUpgrading = false
            let succeededPaths = Set(results.filter { $0.success }.map(\.path))
            var upgradedTokens = Set<String>()
            for idx in records.indices where succeededPaths.contains(records[idx].bundleURL.path) {
                let liveVersion = FileSafety.appBundleInfo(at: records[idx].bundleURL)?.version
                if let liveVersion, !liveVersion.isEmpty, liveVersion != "—" {
                    records[idx].currentVersion = liveVersion
                }
                if let bundle = Bundle(url: records[idx].bundleURL),
                   let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
                   !build.isEmpty {
                    records[idx].currentBuild = build
                }
                if let token = records[idx].homebrewCaskToken {
                    upgradedTokens.insert(token.lowercased())
                }
                if !records[idx].hasNewerVersion {
                    records[idx].status = .upToDate
                    records[idx].errorMessage = L("Upgraded via Homebrew.")
                    selectedIDs.remove(records[idx].id)
                } else {
                    records[idx].errorMessage = L("Homebrew exited cleanly, but the app version on disk has not changed yet. Quit the app and check again.")
                }
            }
            if !upgradedTokens.isEmpty && homebrewSnapshot != nil {
                await runHomebrewScan()
            }
            let failures = results.filter { !$0.success && !$0.skipped }.count
            let skippedCount = results.filter { $0.skipped }.count
            let op = OperationOutcome(
                title: failures == 0 && skippedCount == 0
                    ? L("Homebrew upgrade complete")
                    : L("Homebrew upgrade finished with issues"),
                message: failures == 0 && skippedCount == 0
                    ? L("Selected Homebrew Casks were upgraded without requiring an administrator password.")
                    : L("Some Homebrew Casks could not be upgraded or were skipped. Review the details below."),
                results: results,
                bytes: 0,
                startedAt: started,
                finishedAt: Date()
            )
            outcome = op
            persistCache()
            history.record(module: .updater, actionKey: "Upgrade Homebrew packages", outcome: op, movedToTrash: false)
            if failures == 0 && skippedCount == 0 {
                SoundPlayer.playSuccess(enabled: settings.soundEnabled, name: settings.soundName)
            }
        }
    }

    // MARK: Selection

    func toggle(_ record: AppUpdateRecord) {
        guard record.status == .available else { return }
        if selectedIDs.contains(record.id) {
            selectedIDs.remove(record.id)
        } else {
            selectedIDs.insert(record.id)
        }
    }

    func selectAll(_ records: [AppUpdateRecord]? = nil) {
        let pool = records ?? availableRecords
        selectedIDs.formUnion(pool.filter { $0.status == .available }.map(\.id))
    }

    func matchingAvailableRecords(query: String) -> [AppUpdateRecord] {
        availableRecords.filter {
            (sourceFilter == nil || $0.source == sourceFilter) && $0.matchesSearch(query)
        }
    }

    func selectAll(query: String) {
        selectedIDs.formUnion(matchingAvailableRecords(query: query).map(\.id))
    }

    func deselectVisible(_ records: [AppUpdateRecord]) {
        selectedIDs.subtract(records.filter { $0.status == .available }.map(\.id))
    }

    func deselectVisible(query: String) {
        deselectVisible(matchingAvailableRecords(query: query))
    }

    func deselectAll() {
        selectedIDs.removeAll()
    }

    // MARK: Review

    func beginReview() {
        let chosen = selectedRecords
        guard !chosen.isEmpty else {
            toast(L("Nothing is selected. Tick one or more updates, then review."))
            return
        }
        reviewRecords = chosen
        reviewIDs = Set(chosen.map { $0.id })
        showReview = true
    }

    func toggleReview(_ record: AppUpdateRecord) {
        if reviewIDs.contains(record.id) {
            reviewIDs.remove(record.id)
        } else {
            reviewIDs.insert(record.id)
        }
    }

    var allReviewSelected: Bool {
        let ids = Set(reviewRecords.map(\.id))
        return !ids.isEmpty && ids.isSubset(of: reviewIDs)
    }

    func selectAllReview() {
        reviewIDs = Set(reviewRecords.map(\.id))
    }

    func deselectAllReview() {
        reviewIDs.removeAll()
    }

    func requestOpenSelected() {
        let chosen = reviewRecords.filter { reviewIDs.contains($0.id) }
        guard !chosen.isEmpty else {
            toast(L("Select at least one update to open."))
            return
        }
        showReview = false
        open(chosen, title: L("Update pages opened"))
    }

    func openSingle(_ record: AppUpdateRecord) {
        if record.status == .noChannel {
            openApp(record)
            return
        }
        open([record], title: L("Update page opened"))
    }

    private func open(_ chosen: [AppUpdateRecord], title: String) {
        isOpening = true
        var results: [ItemResult] = []
        var openedSystemPage: URL?
        for record in chosen {
            guard let url = record.actionURL else {
                results.append(ItemResult(
                    path: record.bundleURL.path,
                    name: record.appName,
                    category: .app,
                    success: false,
                    message: L("No update page is available for this app.")
                ))
                continue
            }
            if [AppUpdateSource.appStore, .appleSoftwareUpdate].contains(record.source), openedSystemPage == url {
                results.append(ItemResult(
                    path: record.bundleURL.path,
                    name: record.appName,
                    category: .app,
                    success: true,
                    message: L("The same system page is already open.")
                ))
                continue
            }
            let success = SystemActions.open(url)
            if success {
                if [AppUpdateSource.appStore, .appleSoftwareUpdate].contains(record.source) {
                    openedSystemPage = url
                }
                if let index = records.firstIndex(where: { $0.id == record.id }) {
                    records[index].openedAt = Date()
                }
                results.append(ItemResult(
                    path: record.bundleURL.path,
                    name: record.appName,
                    category: .app,
                    success: true,
                    message: [.appStore, .appleSoftwareUpdate].contains(record.source)
                        ? L("Opened the supported system page.")
                        : L("Opened the vendor's update page."),
                    bytes: 0
                ))
            } else {
                results.append(ItemResult(
                    path: record.bundleURL.path,
                    name: record.appName,
                    category: .app,
                    success: false,
                    message: L("macOS could not open this address.")
                ))
            }
        }
        isOpening = false
        let succeeded = results.filter { $0.success }.count
        let failure = results.filter { !$0.success }.count
        let message: String
        if failure == 0 {
            message = L("Your browser or the supported system page is now open. Finish the update there.")
        } else if succeeded == 0 {
            message = L("No update page could be opened. Nothing was changed.")
        } else {
            message = L("Some update pages could not be opened. Nothing was changed for those apps.")
        }
        let operation = OperationOutcome(
            title: title,
            message: message,
            results: results,
            bytes: 0,
            startedAt: Date(),
            finishedAt: Date()
        )
        outcome = operation
        persistCache()
        history.record(module: .updater, actionKey: "Open app updates", outcome: operation, movedToTrash: false)
        if failure > 0 {
            toast(L("Some update pages could not be opened"))
        } else {
            SoundPlayer.playSuccess(enabled: settings.soundEnabled, name: settings.soundName)
        }
    }

    // MARK: Ignore and reveal

    func ignore(_ record: AppUpdateRecord) {
        ignoreList.add(record.bundleURL)
        records.removeAll { $0.id == record.id }
        selectedIDs.remove(record.id)
        reviewRecords.removeAll { $0.id == record.id }
        reviewIDs.remove(record.id)
        if reviewRecords.isEmpty { showReview = false }
        persistCache()
        toast(L("Added to the ignore list") + ": " + record.appName)
    }

    func reveal(_ record: AppUpdateRecord) {
        SystemActions.reveal(record.bundleURL)
    }

    func openApp(_ record: AppUpdateRecord) {
        SystemActions.open(record.bundleURL)
    }

    func copyFeed(_ record: AppUpdateRecord) {
        guard let url = record.feedURL else {
            toast(L("This app has no update feed to copy."))
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        toast(L("Update feed address copied."))
    }

    func copyDownload(_ record: AppUpdateRecord) {
        guard let url = record.actionURL else {
            toast(L("This app has no update page to copy."))
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        toast(L("Update page address copied."))
    }

    // MARK: Homebrew CLI & packages

    var isBrewInstalled: Bool {
        HomebrewScanner.resolvedBrewPath() != nil
    }

    var brewPackages: [HomebrewPackage] {
        homebrewSnapshot?.packages ?? []
    }

    var brewOutdatedPackages: [HomebrewPackage] {
        homebrewSnapshot?.outdated ?? []
    }

    var brewPinnedPackages: [HomebrewPackage] {
        homebrewSnapshot?.pinned ?? []
    }

    var brewFormulaeCount: Int {
        homebrewSnapshot?.formulae.count ?? 0
    }

    var brewCasksCount: Int {
        homebrewSnapshot?.casks.count ?? 0
    }

    var installedBrewByID: [String: HomebrewPackage] {
        Dictionary(uniqueKeysWithValues: brewPackages.map { ($0.id, $0) })
    }

    var selectedBrewPackages: [HomebrewPackage] {
        brewOutdatedPackages.filter { selectedBrewIDs.contains($0.id) }
    }

    /// Total actionable updates across Apps, Homebrew, and CLI Tools without
    /// double-counting Homebrew Casks already listed as available app updates.
    var extraBrewOutdatedCount: Int {
        let appCaskTokens = Set(availableRecords.compactMap { $0.homebrewCaskToken?.lowercased() })
        return brewOutdatedPackages.filter { pkg in
            !(pkg.kind == .cask && appCaskTokens.contains(pkg.name.lowercased()))
        }.count
    }

    var cliOutdatedCount: Int {
        cliOutdatedTools.count
    }

    var totalActionableUpdatesCount: Int {
        availableRecords.count + extraBrewOutdatedCount + cliOutdatedCount
    }

    var hasAnyUpdateScan: Bool {
        lastScan != nil || homebrewSnapshot != nil || cliToolsSnapshot != nil
    }

    var latestAnyUpdateScan: Date? {
        [lastScan, homebrewSnapshot?.scannedAt, cliToolsSnapshot?.scannedAt].compactMap { $0 }.max()
    }

    /// Compact breakdown string for Overview & Quick Actions (e.g. `"1 app · 13 brew · 6 CLI"`).
    var updatesBreakdownNote: String {
        guard hasAnyUpdateScan else { return L("No scan results yet.") }
        let apps = availableRecords.count
        let brew = extraBrewOutdatedCount
        let cli = cliOutdatedCount
        let total = apps + brew + cli
        guard total > 0 else { return Fmt.availableUpdates(0) }
        var parts: [String] = []
        if apps > 0 { parts.append(apps == 1 ? L("1 app") : L("%d apps", apps)) }
        if brew > 0 { parts.append(L("%d brew", brew)) }
        if cli > 0 { parts.append(L("%d CLI", cli)) }
        if parts.count >= 2 {
            return parts.joined(separator: " · ")
        }
        return Fmt.availableUpdates(total)
    }

    var featuredInstallPackages: [HomebrewPackage] {
        let installed = installedBrewByID
        return HomebrewFeaturedCatalog.packages.map { item in
            if let existing = installed[item.id] {
                return existing
            }
            return item
        }
    }

    func selectMode(_ newMode: Mode) {
        mode = newMode
        if newMode == .homebrew, homebrewSnapshot == nil, isBrewInstalled, !isScanningHomebrew {
            startHomebrewScan()
        } else if newMode == .cliTools, cliToolsSnapshot == nil, !isScanningCLITools {
            startCLIToolsScan()
        }
    }

    func startHomebrewScan() {
        brewScanTask?.cancel()
        brewScanTask = Task { await runHomebrewScan() }
    }

    func runHomebrewScan() async {
        guard isBrewInstalled else {
            homebrewSnapshot = nil
            isScanningHomebrew = false
            return
        }
        brewCancelFlag.cancel()
        let flag = CancelFlag()
        brewCancelFlag = flag
        isScanningHomebrew = true
        homebrewProgress = 0.05
        homebrewPhase = L("Checking Homebrew…")

        let relay = ScanProgressRelay { update in
            Task { @MainActor in
                guard self.brewCancelFlag === flag, !flag.isCancelled, self.isScanningHomebrew else { return }
                self.homebrewProgress = max(0.01, min(0.99, update.fraction))
                self.homebrewPhase = update.message
            }
        }

        let snapshot = await Task.detached(priority: .userInitiated) {
            HomebrewScanner.scan(
                progress: { relay.send($0) },
                cancelled: { flag.isCancelled }
            )
        }.value

        guard flag === brewCancelFlag else { return }
        guard !flag.isCancelled else {
            isScanningHomebrew = false
            homebrewProgress = 0
            homebrewPhase = L("Scan cancelled")
            toast(L("Homebrew scan cancelled"))
            return
        }

        isScanningHomebrew = false
        homebrewProgress = 1
        homebrewPhase = L("Homebrew scan complete")
        if let snapshot {
            homebrewSnapshot = snapshot
            selectedBrewIDs = selectedBrewIDs.intersection(Set(snapshot.outdated.map(\.id)))
            persistCache()
            refreshSearchInstallStatus()
        }
    }

    func cancelHomebrewScan() {
        guard isScanningHomebrew else { return }
        brewCancelFlag.cancel()
        brewScanTask?.cancel()
        isScanningHomebrew = false
        homebrewProgress = 0
        homebrewPhase = L("Scan cancelled")
        toast(L("Homebrew scan cancelled"))
    }

    // MARK: Homebrew selection

    func toggleBrew(_ package: HomebrewPackage) {
        guard package.isOutdated && !package.isPinned else { return }
        if selectedBrewIDs.contains(package.id) {
            selectedBrewIDs.remove(package.id)
        } else {
            selectedBrewIDs.insert(package.id)
        }
    }

    func selectAllBrew(_ packages: [HomebrewPackage]? = nil) {
        let pool = packages ?? brewOutdatedPackages
        selectedBrewIDs.formUnion(pool.filter { $0.isOutdated && !$0.isPinned }.map(\.id))
    }

    func selectAllBrew(query: String) {
        let matching = brewOutdatedPackages.filter { $0.matchesSearch(query) }
        selectAllBrew(matching)
    }

    func deselectVisibleBrew(_ packages: [HomebrewPackage]) {
        selectedBrewIDs.subtract(packages.map(\.id))
    }

    func deselectVisibleBrew(query: String) {
        let matching = brewOutdatedPackages.filter { $0.matchesSearch(query) }
        deselectVisibleBrew(matching)
    }

    func deselectAllBrew() {
        selectedBrewIDs.removeAll()
    }

    // MARK: Homebrew catalog search

    func searchHomebrew(query overrideQuery: String? = nil) {
        let raw = overrideQuery ?? homebrewSearchQuery
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let overrideQuery {
            homebrewSearchQuery = overrideQuery
        }
        guard !trimmed.isEmpty else {
            clearHomebrewSearch()
            return
        }
        guard isBrewInstalled else {
            toast(L("Homebrew is not installed on this Mac."))
            return
        }
        brewSearchCancelFlag.cancel()
        brewSearchTask?.cancel()
        let flag = CancelFlag()
        brewSearchCancelFlag = flag
        isSearchingHomebrew = true
        hasSearchedHomebrew = true
        let scope = homebrewSearchScope
        let installed = installedBrewByID

        brewSearchTask = Task {
            let results = await Task.detached(priority: .userInitiated) {
                HomebrewScanner.search(
                    query: trimmed,
                    scope: scope,
                    installedByID: installed,
                    cancelled: { flag.isCancelled }
                )
            }.value
            guard flag === self.brewSearchCancelFlag, !flag.isCancelled else { return }
            self.isSearchingHomebrew = false
            self.homebrewSearchResults = results
        }
    }

    func clearHomebrewSearch() {
        brewSearchCancelFlag.cancel()
        brewSearchTask?.cancel()
        homebrewSearchQuery = ""
        homebrewSearchResults = []
        isSearchingHomebrew = false
        hasSearchedHomebrew = false
    }

    private func refreshSearchInstallStatus() {
        guard !homebrewSearchResults.isEmpty else { return }
        let installed = installedBrewByID
        homebrewSearchResults = homebrewSearchResults.map { item in
            if let live = installed[item.id] {
                return live
            }
            var copy = item
            copy.isInstalled = false
            copy.isOutdated = false
            copy.installedVersion = nil
            return copy
        }
    }

    // MARK: Homebrew CLI actions

    func requestBrewAction(_ action: HomebrewPendingAction) {
        guard isBrewInstalled else {
            toast(L("Homebrew is not installed on this Mac."))
            return
        }
        guard !isBrewBusy else {
            toast(L("Another Homebrew operation is already running."))
            return
        }
        pendingBrewAction = action
    }

    func performBrewAction(_ action: HomebrewPendingAction) {
        guard !isBrewBusy, let brew = HomebrewScanner.resolvedBrewPath() else { return }
        pendingBrewAction = nil
        isBrewBusy = true

        switch action {
        case .updateHomebrew:
            brewActionPhase = L("Running `brew update`…")
        case .upgradeAll:
            brewActionPhase = L("Upgrading all Homebrew packages…")
        case .upgradePackages(let pkgs):
            brewActionPhase = pkgs.count == 1
                ? L("Upgrading %@…", pkgs[0].title)
                : L("Upgrading %d Homebrew packages…", pkgs.count)
        case .installPackage(let pkg):
            brewActionPhase = L("Installing %@…", pkg.title)
        case .reinstallPackage(let pkg):
            brewActionPhase = L("Reinstalling %@…", pkg.title)
        case .uninstallPackage(let pkg):
            brewActionPhase = L("Uninstalling %@…", pkg.title)
        case .cleanup:
            brewActionPhase = L("Running `brew cleanup`…")
        case .autoremove:
            brewActionPhase = L("Running `brew autoremove`…")
        }

        Task {
            let started = Date()
            let (title, successMsg, failureMsg, actionKey, results) = await Task.detached(priority: .userInitiated) {
                () -> (String, String, String, String, [ItemResult]) in
                switch action {
                case .updateHomebrew:
                    let run = HomebrewScanner.runBrewUpdate(brew: brew)
                    let detail = Self.condensedOutput(run, fallbackSuccess: L("Homebrew formulae and casks are up to date."))
                    let item = ItemResult(
                        path: brew,
                        name: "Homebrew",
                        category: .app,
                        success: run.succeeded,
                        message: detail,
                        bytes: 0
                    )
                    return (
                        run.succeeded ? L("Homebrew updated") : L("Homebrew update failed"),
                        L("Homebrew CLI and package definitions have been updated."),
                        L("`brew update` exited with an error. Review the details below."),
                        "Update Homebrew",
                        [item]
                    )

                case .upgradeAll:
                    let run = HomebrewScanner.runBrewUpgradeAll(brew: brew)
                    let detail = Self.condensedOutput(run, fallbackSuccess: L("All outdated Homebrew packages were upgraded."))
                    let item = ItemResult(
                        path: brew,
                        name: "brew upgrade",
                        category: .app,
                        success: run.succeeded,
                        message: detail,
                        bytes: 0
                    )
                    return (
                        run.succeeded ? L("Homebrew upgrade complete") : L("Homebrew upgrade finished with issues"),
                        L("Outdated Homebrew packages were upgraded."),
                        L("`brew upgrade` reported issues. Review the details below."),
                        "Upgrade Homebrew packages",
                        [item]
                    )

                case .upgradePackages(let pkgs):
                    var out: [ItemResult] = []
                    for pkg in pkgs {
                        let run = HomebrewScanner.runBrewUpgrade(brew: brew, package: pkg)
                        let detail = Self.condensedOutput(run, fallbackSuccess: L("Upgraded via `%@`.", pkg.upgradeCommand))
                        out.append(ItemResult(
                            path: pkg.fullName,
                            name: pkg.title,
                            category: .app,
                            success: run.succeeded,
                            message: detail,
                            bytes: 0
                        ))
                    }
                    let failed = out.filter { !$0.success }.count
                    return (
                        failed == 0 ? L("Homebrew upgrade complete") : L("Homebrew upgrade finished with issues"),
                        L("Selected Homebrew packages were upgraded."),
                        L("Some Homebrew packages could not be upgraded. Review the details below."),
                        "Upgrade Homebrew packages",
                        out
                    )

                case .installPackage(let pkg):
                    let run = HomebrewScanner.runBrewInstall(brew: brew, package: pkg)
                    let detail = Self.condensedOutput(run, fallbackSuccess: L("Installed via `%@`.", pkg.installCommand))
                    let item = ItemResult(
                        path: pkg.fullName,
                        name: pkg.title,
                        category: .app,
                        success: run.succeeded,
                        message: detail,
                        bytes: 0
                    )
                    return (
                        run.succeeded ? L("Installed %@", pkg.title) : L("Install failed"),
                        L("%@ was installed with Homebrew.", pkg.title),
                        L("Homebrew could not install %@. Review the details below.", pkg.title),
                        "Install Homebrew package",
                        [item]
                    )

                case .reinstallPackage(let pkg):
                    let run = HomebrewScanner.runBrewReinstall(brew: brew, package: pkg)
                    let detail = Self.condensedOutput(run, fallbackSuccess: L("Reinstalled via `%@`.", pkg.reinstallCommand))
                    let item = ItemResult(
                        path: pkg.fullName,
                        name: pkg.title,
                        category: .app,
                        success: run.succeeded,
                        message: detail,
                        bytes: 0
                    )
                    return (
                        run.succeeded ? L("Reinstalled %@", pkg.title) : L("Reinstall failed"),
                        L("%@ was reinstalled with Homebrew.", pkg.title),
                        L("Homebrew could not reinstall %@. Review the details below.", pkg.title),
                        "Reinstall Homebrew package",
                        [item]
                    )

                case .uninstallPackage(let pkg):
                    let run = HomebrewScanner.runBrewUninstall(brew: brew, package: pkg)
                    let detail = Self.condensedOutput(run, fallbackSuccess: L("Uninstalled via `%@`.", pkg.uninstallCommand))
                    let item = ItemResult(
                        path: pkg.fullName,
                        name: pkg.title,
                        category: .app,
                        success: run.succeeded,
                        message: detail,
                        bytes: 0
                    )
                    return (
                        run.succeeded ? L("Uninstalled %@", pkg.title) : L("Uninstall failed"),
                        L("%@ was uninstalled with Homebrew.", pkg.title),
                        L("Homebrew could not uninstall %@. Review the details below.", pkg.title),
                        "Uninstall Homebrew package",
                        [item]
                    )

                case .cleanup:
                    let run = HomebrewScanner.runBrewCleanup(brew: brew)
                    let detail = Self.condensedOutput(run, fallbackSuccess: L("Removed old downloads and stale versions."))
                    let item = ItemResult(
                        path: brew,
                        name: "brew cleanup",
                        category: .app,
                        success: run.succeeded,
                        message: detail,
                        bytes: 0
                    )
                    return (
                        run.succeeded ? L("Homebrew cleanup complete") : L("Homebrew cleanup finished with issues"),
                        L("Old Homebrew downloads and versions were cleaned up."),
                        L("`brew cleanup` reported issues. Review the details below."),
                        "Clean up Homebrew",
                        [item]
                    )

                case .autoremove:
                    let run = HomebrewScanner.runBrewAutoremove(brew: brew)
                    let detail = Self.condensedOutput(run, fallbackSuccess: L("Removed unused Homebrew dependencies."))
                    let item = ItemResult(
                        path: brew,
                        name: "brew autoremove",
                        category: .app,
                        success: run.succeeded,
                        message: detail,
                        bytes: 0
                    )
                    return (
                        run.succeeded ? L("Unused dependencies removed") : L("Autoremove finished with issues"),
                        L("Unused Homebrew dependencies were removed."),
                        L("`brew autoremove` reported issues. Review the details below."),
                        "Autoremove Homebrew dependencies",
                        [item]
                    )
                }
            }.value

            isBrewBusy = false
            brewActionPhase = ""

            let failures = results.filter { !$0.success }.count
            let op = OperationOutcome(
                title: title,
                message: failures == 0 ? successMsg : failureMsg,
                results: results,
                bytes: 0,
                startedAt: started,
                finishedAt: Date()
            )
            outcome = op
            history.record(module: .updater, actionKey: actionKey, outcome: op, movedToTrash: false)
            if failures == 0 {
                SoundPlayer.playSuccess(enabled: settings.soundEnabled, name: settings.soundName)
            }
            await runHomebrewScan()
            syncAppRecordsWithHomebrew()
        }
    }

    private func syncAppRecordsWithHomebrew() {
        guard !records.isEmpty else { return }
        let installedCasks = Dictionary(
            uniqueKeysWithValues: brewPackages
                .filter { $0.kind == .cask }
                .map { ($0.name.lowercased(), $0) }
        )
        var changed = false
        for idx in records.indices {
            guard let token = records[idx].homebrewCaskToken?.lowercased() else { continue }
            if !FileManager.default.fileExists(atPath: records[idx].bundleURL.path) {
                continue
            }
            if let info = FileSafety.appBundleInfo(at: records[idx].bundleURL),
               !info.version.isEmpty, info.version != "—" {
                if records[idx].currentVersion != info.version {
                    records[idx].currentVersion = info.version
                    changed = true
                }
            }
            if let cask = installedCasks[token], !cask.isOutdated, records[idx].source == .homebrew, records[idx].status == .available {
                records[idx].status = .upToDate
                records[idx].latestVersion = records[idx].currentVersion
                records[idx].errorMessage = L("Homebrew reports this cask is current.")
                selectedIDs.remove(records[idx].id)
                changed = true
            } else if records[idx].status == .available && !records[idx].hasNewerVersion {
                records[idx].status = .upToDate
                records[idx].errorMessage = L("Upgraded via Homebrew.")
                selectedIDs.remove(records[idx].id)
                changed = true
            }
        }
        // Drop uninstalled apps whose bundles no longer exist on disk.
        let before = records.count
        records.removeAll { $0.homebrewCaskToken != nil && !FileManager.default.fileExists(atPath: $0.bundleURL.path) }
        if records.count != before { changed = true }
        if changed {
            persistCache()
        }
    }

    func togglePin(_ package: HomebrewPackage) {
        guard package.kind == .formula, !isBrewBusy, let brew = HomebrewScanner.resolvedBrewPath() else { return }
        let shouldPin = !package.isPinned
        isBrewBusy = true
        brewActionPhase = shouldPin ? L("Pinning %@…", package.name) : L("Unpinning %@…", package.name)
        Task {
            let run = await Task.detached(priority: .userInitiated) {
                HomebrewScanner.runBrewPin(brew: brew, name: package.name, pin: shouldPin)
            }.value
            isBrewBusy = false
            brewActionPhase = ""
            if run.succeeded {
                toast(shouldPin ? L("Pinned %@", package.name) : L("Unpinned %@", package.name))
                await runHomebrewScan()
            } else {
                let err = run.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                toast(err.isEmpty ? L("Could not change pin state for %@.", package.name) : String(err.prefix(160)))
            }
        }
    }

    func runBrewDoctor() {
        guard !isBrewBusy, let brew = HomebrewScanner.resolvedBrewPath() else { return }
        isBrewBusy = true
        brewActionPhase = L("Running `brew doctor`…")
        Task {
            let run = await Task.detached(priority: .userInitiated) {
                HomebrewScanner.runBrewDoctor(brew: brew)
            }.value
            isBrewBusy = false
            brewActionPhase = ""
            let combined = run.combined.trimmingCharacters(in: .whitespacesAndNewlines)
            brewDiagnostics = HomebrewDiagnosticsReport(
                title: run.succeeded ? L("Homebrew Doctor — Ready to brew") : L("Homebrew Doctor — Warnings found"),
                succeeded: run.succeeded,
                output: combined.isEmpty ? L("Your system is ready to brew.") : combined
            )
        }
    }

    func copyBrewCommand(_ command: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        toast(L("Copied `%@`", command))
    }

    func copyBrewInstallCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(HomebrewScanner.installCommand, forType: .string)
        toast(L("Homebrew install command copied."))
    }

    func openBrewHomepage(_ package: HomebrewPackage) {
        guard let url = package.homepage ?? package.brewPageURL else { return }
        _ = SystemActions.open(url)
    }

    private nonisolated static func condensedOutput(_ run: ProcessResult, fallbackSuccess: String) -> String {
        HomebrewScanner.summarizeOutput(
            run,
            fallback: run.succeeded ? fallbackSuccess : L("Homebrew exited with code %d.", run.status)
        )
    }

    // MARK: CLI Tools & Global Managers

    var cliTools: [CLIToolRecord] {
        cliToolsSnapshot?.tools ?? []
    }

    var cliStandaloneTools: [CLIToolRecord] {
        cliToolsSnapshot?.standaloneTools ?? []
    }

    var cliOutdatedTools: [CLIToolRecord] {
        cliToolsSnapshot?.outdatedTools ?? []
    }

    var selectedCLITools: [CLIToolRecord] {
        cliTools.filter { selectedCLIIDs.contains($0.id) && $0.canUpdate }
    }

    func startCLIToolsScan() {
        cliScanTask?.cancel()
        cliScanTask = Task { await runCLIToolsScan() }
    }

    func runCLIToolsScan() async {
        cliCancelFlag.cancel()
        let flag = CancelFlag()
        cliCancelFlag = flag
        isScanningCLITools = true
        cliToolsProgress = 0.05
        cliToolsPhase = L("Scanning CLI tools…")

        let relay = ScanProgressRelay { update in
            Task { @MainActor in
                guard self.cliCancelFlag === flag, !flag.isCancelled, self.isScanningCLITools else { return }
                self.cliToolsProgress = max(0.01, min(0.99, update.fraction))
                self.cliToolsPhase = update.message
            }
        }

        let snapshot = await Task.detached(priority: .userInitiated) {
            CLIToolScanner.scan(
                progress: { relay.send($0) },
                cancelled: { flag.isCancelled }
            )
        }.value

        guard flag === cliCancelFlag else { return }
        guard !flag.isCancelled else {
            isScanningCLITools = false
            cliToolsProgress = 0
            cliToolsPhase = L("Scan cancelled")
            toast(L("CLI tools scan cancelled"))
            return
        }

        isScanningCLITools = false
        cliToolsProgress = 1
        cliToolsPhase = L("CLI tools scan complete")
        cliToolsSnapshot = snapshot
        selectedCLIIDs = selectedCLIIDs.intersection(Set(snapshot.tools.map(\.id)))
        persistCache()
    }

    func cancelCLIToolsScan() {
        guard isScanningCLITools else { return }
        cliCancelFlag.cancel()
        cliScanTask?.cancel()
        isScanningCLITools = false
        cliToolsProgress = 0
        cliToolsPhase = L("Scan cancelled")
        toast(L("CLI tools scan cancelled"))
    }

    func toggleCLI(_ tool: CLIToolRecord) {
        guard tool.canUpdate else { return }
        if selectedCLIIDs.contains(tool.id) {
            selectedCLIIDs.remove(tool.id)
        } else {
            selectedCLIIDs.insert(tool.id)
        }
    }

    func selectAllCLI(_ tools: [CLIToolRecord]? = nil) {
        let pool = tools ?? cliOutdatedTools
        selectedCLIIDs.formUnion(pool.filter(\.canUpdate).map(\.id))
    }

    func selectAllCLI(query: String) {
        let matching = cliTools.filter {
            $0.canUpdate && (cliToolFilter != .outdated || $0.isOutdated) && $0.matchesSearch(query)
        }
        selectAllCLI(matching)
    }

    func deselectVisibleCLI(_ tools: [CLIToolRecord]) {
        selectedCLIIDs.subtract(tools.map(\.id))
    }

    func deselectVisibleCLI(query: String) {
        let matching = cliTools.filter { $0.matchesSearch(query) }
        deselectVisibleCLI(matching)
    }

    func deselectAllCLI() {
        selectedCLIIDs.removeAll()
    }

    func requestCLIAction(_ action: CLIPendingAction) {
        guard !isCLIBusy else {
            toast(L("Another CLI operation is already running."))
            return
        }
        pendingCLIAction = action
    }

    func performCLIAction(_ action: CLIPendingAction) {
        guard !isCLIBusy else { return }
        pendingCLIAction = nil
        isCLIBusy = true
        switch action {
        case .updateTools(let tools):
            cliActionPhase = tools.count == 1
                ? L("Updating %@…", tools[0].name)
                : L("Updating %d CLI tools…", tools.count)
        case .uninstallTool(let tool):
            cliActionPhase = L("Uninstalling %@…", tool.name)
        }

        Task {
            let started = Date()
            let (title, successMsg, failureMsg, actionKey, results) = await Task.detached(priority: .userInitiated) {
                () -> (String, String, String, String, [ItemResult]) in
                switch action {
                case .updateTools(let tools):
                    var out: [ItemResult] = []
                    for tool in tools {
                        let run = CLIToolScanner.runUpdate(tool: tool)
                        let detail = CLIToolScanner.summarizeOutput(
                            run,
                            fallback: run.succeeded ? L("Updated via `%@`.", tool.updateCommand) : L("Update exited with code %d.", run.status)
                        )
                        out.append(ItemResult(
                            path: tool.executablePath,
                            name: tool.name,
                            category: .app,
                            success: run.succeeded,
                            message: detail,
                            bytes: 0
                        ))
                    }
                    let failed = out.filter { !$0.success }.count
                    return (
                        failed == 0 ? L("CLI update complete") : L("CLI update finished with issues"),
                        L("Selected CLI tools were updated."),
                        L("Some CLI tools could not be updated. Review the details below."),
                        "Update CLI tools",
                        out
                    )

                case .uninstallTool(let tool):
                    let run = CLIToolScanner.runUninstall(tool: tool)
                    let detail = CLIToolScanner.summarizeOutput(
                        run,
                        fallback: run.succeeded ? L("Uninstalled via `%@`.", tool.uninstallCommand ?? tool.identifier) : L("Uninstall exited with code %d.", run.status)
                    )
                    let item = ItemResult(
                        path: tool.executablePath,
                        name: tool.name,
                        category: .app,
                        success: run.succeeded,
                        message: detail,
                        bytes: 0
                    )
                    return (
                        run.succeeded ? L("Uninstalled %@", tool.name) : L("Uninstall failed"),
                        L("%@ was removed.", tool.name),
                        L("Could not uninstall %@. Review the details below.", tool.name),
                        "Uninstall CLI tool",
                        [item]
                    )
                }
            }.value

            isCLIBusy = false
            cliActionPhase = ""

            let failures = results.filter { !$0.success }.count
            let op = OperationOutcome(
                title: title,
                message: failures == 0 ? successMsg : failureMsg,
                results: results,
                bytes: 0,
                startedAt: started,
                finishedAt: Date()
            )
            outcome = op
            history.record(module: .updater, actionKey: actionKey, outcome: op, movedToTrash: false)
            if failures == 0 {
                SoundPlayer.playSuccess(enabled: settings.soundEnabled, name: settings.soundName)
            }
            await runCLIToolsScan()
        }
    }

    func revealCLITool(_ tool: CLIToolRecord) {
        let url = URL(fileURLWithPath: tool.executablePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            toast(L("File not found on disk."))
            return
        }
        SystemActions.reveal(url)
    }

    // MARK: Toast

    func toast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if !Task.isCancelled { self.toast = nil }
        }
    }
}
