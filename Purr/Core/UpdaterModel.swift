import Foundation
import SwiftUI
import AppKit

@MainActor
final class UpdaterModel: ObservableObject {
    let settings: AppSettings
    let ignoreList: IgnoreListStore
    let history: HistoryStore
    private let cacheStore: ScanCacheStore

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

    private var scanTask: Task<Void, Never>?
    private var cancelFlag = CancelFlag()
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
    }

    func persistCache() {
        guard let scannedAt = lastScan else { return }
        cacheStore.save(
            CachedUpdaterScan(records: records, skipped: skipped, notes: notes, scannedAt: scannedAt),
            for: .updater
        )
    }

    func clearCachedResults() {
        records = []
        skipped = []
        notes = []
        selectedIDs.removeAll()
        lastScan = nil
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
        if let last = settings.lastAppUpdateCheck, Date().timeIntervalSince(last) < 86_400 { return }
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
        guard !isUpgrading, let brew = FsTool.brewPath else { return }
        pendingBrewUpgrade = nil
        isUpgrading = true
        let eligible = targets.filter { $0.homebrewCaskToken != nil }
        Task {
            let started = Date()
            let results = await Task.detached(priority: .userInitiated) { () -> [ItemResult] in
                var out: [ItemResult] = []
                for record in eligible {
                    guard let token = record.homebrewCaskToken else { continue }
                    let run = Shell.run(brew, ["upgrade", "--cask", token], timeout: 180)
                    let msg: String
                    if run.succeeded {
                        msg = L("Upgraded via `brew upgrade --cask %@`.", token)
                    } else {
                        let detail = run.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                        msg = detail.isEmpty ? L("Homebrew upgrade exited with code %d.", run.status) : String(detail.prefix(240))
                    }
                    out.append(ItemResult(
                        path: record.bundleURL.path,
                        name: record.appName,
                        category: .app,
                        success: run.succeeded,
                        skipped: false,
                        message: msg,
                        bytes: 0
                    ))
                }
                return out
            }.value

            isUpgrading = false
            let succeededPaths = Set(results.filter { $0.success }.map(\.path))
            for idx in records.indices where succeededPaths.contains(records[idx].bundleURL.path) {
                if let info = FileSafety.appBundleInfo(at: records[idx].bundleURL) {
                    records[idx].currentVersion = info.version
                } else if let latest = records[idx].latestVersion {
                    records[idx].currentVersion = latest
                }
                records[idx].status = .upToDate
                records[idx].errorMessage = L("Upgraded via Homebrew.")
                selectedIDs.remove(records[idx].id)
            }
            let failures = results.filter { !$0.success }.count
            let op = OperationOutcome(
                title: failures == 0 ? L("Homebrew upgrade complete") : L("Homebrew upgrade finished with issues"),
                message: failures == 0
                    ? L("Selected Homebrew Casks were upgraded without requiring an administrator password.")
                    : L("Some Homebrew Casks could not be upgraded. Review the details below."),
                results: results,
                bytes: 0,
                startedAt: started,
                finishedAt: Date()
            )
            outcome = op
            persistCache()
            history.record(module: .updater, actionKey: "Open app updates", outcome: op, movedToTrash: false)
            if failures == 0 {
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
