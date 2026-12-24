import Foundation
import SwiftUI

@MainActor
final class PrivacyModel: ObservableObject {
    let settings: AppSettings
    let ignoreList: IgnoreListStore
    let history: HistoryStore
    private let cacheStore: ScanCacheStore

    @Published var report: ScanReport?
    @Published var profiles: [BrowserProfileSummary] = []
    @Published var recentItems: [RecentItemSummary] = []
    @Published var tccCategories: [TCCPermissionCategory] = []
    @Published var notes: [String] = []
    @Published var isScanning = false
    @Published var isWorking = false
    @Published var progress: Double = 0
    @Published var phase: String = ""
    @Published var selectedIDs: Set<String> = []
    @Published var categoryFilter: ItemCategory?
    @Published var confirmation: ConfirmationRequest?
    @Published var outcome: OperationOutcome?
    @Published var toast: String?
    @Published var lastScan: Date?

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
        guard let cached = cacheStore.load(CachedPrivacyScan.self, for: .privacy),
              cached.report.scannedAt >= Date().addingTimeInterval(-ScanCacheStore.defaultMaxAge) else {
            return
        }
        var runningByBundle: [String: Bool] = [:]
        func liveRunning(_ bundleID: String) -> Bool {
            if let value = runningByBundle[bundleID] { return value }
            let live = SystemActions.isRunning(bundleID: bundleID)
            runningByBundle[bundleID] = live
            return live
        }
        var restoredReport = cached.report
        restoredReport.items = restoredReport.items.compactMap { item in
            guard item.isInformational || FileSafety.existsIncludingSymlink(item.url) else { return nil }
            var updated = item
            if let bundleID = updated.bundleID {
                let running = liveRunning(bundleID)
                updated.isRunningApp = running
                if updated.category == .browsingHistory
                    || updated.category == .cookies
                    || updated.category == .websiteData
                    || updated.category == .downloadHistory {
                    updated.isProtected = running
                }
            }
            return updated
        }
        report = restoredReport
        profiles = cached.profiles.map { profile in
            var copy = profile
            copy.isRunning = liveRunning(profile.browser.bundleID)
            return copy
        }
        recentItems = cached.recentItems
        tccCategories = cached.tccCategories
        notes = cached.notes
        lastScan = restoredReport.scannedAt
    }

    func persistCache() {
        guard let report else { return }
        cacheStore.save(
            CachedPrivacyScan(
                report: report,
                profiles: profiles,
                recentItems: recentItems,
                tccCategories: tccCategories,
                notes: notes
            ),
            for: .privacy
        )
    }

    func clearCachedResults() {
        report = nil
        profiles = []
        recentItems = []
        tccCategories = []
        notes = []
        selectedIDs.removeAll()
        categoryFilter = nil
        lastScan = nil
    }

    func removeFromReport(_ item: ScanItem) {
        guard var current = report else { return }
        let root = FileSafety.canonicalPathPreservingLastComponent(item.url.standardizedFileURL.path)
        let removedIDs = Set(current.items.filter { candidate in
            candidate.id == item.id || FileSafety.isInside(FileSafety.canonicalPathPreservingLastComponent(candidate.url.standardizedFileURL.path), root: root)
        }.map(\.id))
        current.items.removeAll { removedIDs.contains($0.id) }
        report = current
        selectedIDs.subtract(removedIDs)
        persistCache()
    }

    var items: [ScanItem] { report?.items ?? [] }
    var skipped: [SkippedItem] { report?.skipped ?? [] }

    func isSelectable(_ item: ScanItem) -> Bool {
        !item.isInformational && !item.isProtected && item.category != .recentItems
    }

    func selectedItems() -> [ScanItem] {
        items.filter { selectedIDs.contains($0.id) && isSelectable($0) }
    }

    func filteredItems(query: String, category: ItemCategory? = nil) -> [ScanItem] {
        let activeCategory = category ?? categoryFilter
        let scoped = activeCategory == nil ? items : items.filter { $0.category == activeCategory }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return scoped }
        return scoped.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.path.localizedCaseInsensitiveContains(trimmed)
                || $0.location.localizedCaseInsensitiveContains(trimmed)
                || $0.category.title.localizedCaseInsensitiveContains(trimmed)
        }
    }

    func startScan() {
        scanTask?.cancel()
        scanTask = Task { await runScan() }
    }

    func runScan() async {
        // Each run owns its flag; stopping the previous run cannot be undone.
        cancelFlag.cancel()
        let flag = CancelFlag()
        cancelFlag = flag
        isScanning = true
        progress = 0
        phase = L("Preparing…")
        let ignore = ignoreList.paths
        let relay = ScanProgressRelay { update in
            Task { @MainActor in
                guard !flag.isCancelled else { return }
                self.progress = max(0.01, min(0.99, update.fraction))
                self.phase = update.message
            }
        }
        let result = await Task.detached(priority: .userInitiated) {
            PrivacyScanner.scan(ignoreList: ignore, progress: { relay.send($0) }, cancelled: { flag.isCancelled })
        }.value
        // A newer run replaced this one; it owns the state now.
        guard flag === cancelFlag else { return }
        guard !flag.isCancelled else {
            isScanning = false
            phase = L("Scan cancelled")
            toast(L("Scan cancelled"))
            return
        }
        report = result.report
        settings.lastScan = result.report.scannedAt
        profiles = result.profiles
        recentItems = result.recentItems
        tccCategories = result.tccCategories
        notes = result.notes
        selectedIDs = []
        isScanning = false
        progress = 1
        phase = L("Scan complete")
        lastScan = result.report.scannedAt
        persistCache()
    }

    func cancel() {
        guard isScanning else { return }
        cancelFlag.cancel()
        scanTask?.cancel()
        isScanning = false
        phase = L("Scan cancelled")
        toast(L("Scan cancelled"))
    }

    func toggle(_ item: ScanItem) {
        guard isSelectable(item) else { return }
        if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
    }

    func visibleSelectableItems(query: String, category: ItemCategory? = nil) -> [ScanItem] {
        filteredItems(query: query, category: category).filter { isSelectable($0) }
    }

    func selectAll(query: String, category: ItemCategory? = nil) {
        selectedIDs.formUnion(visibleSelectableItems(query: query, category: category).map(\.id))
    }

    func deselectVisible(query: String, category: ItemCategory? = nil) {
        selectedIDs.subtract(visibleSelectableItems(query: query, category: category).map(\.id))
    }

    func deselectAll() {
        selectedIDs.removeAll()
    }

    func requestClear() {
        let selected = selectedItems()
        guard !selected.isEmpty else {
            toast(L("Clear at least one item."))
            return
        }
        var seen = Set<String>()
        let chosen = (selected + selected.flatMap { PrivacyScanner.sidecarItems(for: $0) })
            .filter { seen.insert($0.id).inserted }
        let includesCookies = chosen.contains { $0.category == .cookies || $0.category == .websiteData }
        var message = L("Selected caches, cookies, history and download records will be moved to the Trash or cleared with the browser's own database. Downloaded files are never deleted.")
        if includesCookies {
            message += "\n\n" + L("Clearing this data will sign you out of websites.")
        }
        let confirmTitle = chosen.count == 1
            ? L("Clear 1 browser item?")
            : L("Clear %d browser items?", chosen.count)
        confirmation = ConfirmationRequest(
            title: confirmTitle,
            message: message,
            actionLabelKey: "Clear",
            isPermanent: false,
            itemCount: chosen.count,
            byteCount: chosen.reduce(0) { $0 + $1.size },
            items: chosen,
            action: .clearBrowserData
        )
    }

    func performClear(_ request: ConfirmationRequest) {
        guard !isWorking else { return }
        confirmation = nil
        isWorking = true
        let ignore = ignoreList.paths
        let chosen = request.items
        Task {
            let before = FileSafety.freeSpace()
            var results: [ItemResult] = []
            var mutatedSQLitePaths = Set<String>()
            // If Chromium browsing history (the History SQLite file) is being trashed
            // in the same batch as download history on the same file, avoid mutating
            // the file with SQLite first (which would trip FileSafety's .changed check).
            let trashedHistoryPaths = Set(
                chosen.filter { $0.category == .browsingHistory && !PrivacyScanner.isFirefoxHistory($0) }.map(\.path)
            )
            let deferredDownloads = chosen.filter { $0.category == .downloadHistory && trashedHistoryPaths.contains($0.path) }
            let ordered = chosen
                .filter { !($0.category == .downloadHistory && trashedHistoryPaths.contains($0.path)) }
                .sorted { lhs, rhs in
                    if lhs.category == .downloadHistory && rhs.category != .downloadHistory { return true }
                    if rhs.category == .downloadHistory && lhs.category != .downloadHistory { return false }
                    return lhs.path < rhs.path
                }
            var trashedPathsSucceeded = Set<String>()
            for item in ordered {
                if item.category == .downloadHistory {
                    let res = await Task.detached(priority: .userInitiated) {
                        PrivacyScanner.clearDownloadHistory(item: item, ignoreList: ignore)
                    }.value
                    if res.success { mutatedSQLitePaths.insert(item.path) }
                    results.append(res)
                    continue
                }
                if PrivacyScanner.isFirefoxHistory(item) {
                    let res = await Task.detached(priority: .userInitiated) {
                        PrivacyScanner.clearFirefoxHistory(item: item, ignoreList: ignore)
                    }.value
                    if res.success { mutatedSQLitePaths.insert(item.path) }
                    results.append(res)
                    continue
                }
                let requiresQuit = item.category == .cookies || item.category == .browsingHistory || item.category == .websiteData
                if requiresQuit, let bundleID = item.bundleID, SystemActions.isRunning(bundleID: bundleID) {
                    results.append(ItemResult(path: item.path, name: item.name, category: item.category, success: false, skipped: true, message: L("This browser is running. Quit it and rescan before clearing history or cookies."), bytes: 0))
                    continue
                }
                let outcome = await Task.detached(priority: .userInitiated) {
                    FileSafety.moveToTrash([item], scope: .privacy, ignoreList: ignore)
                }.value
                for res in outcome.results where res.success {
                    trashedPathsSucceeded.insert(res.path)
                }
                results.append(contentsOf: outcome.results)
            }
            for item in deferredDownloads {
                let historyResult = results.first { $0.path == item.path && $0.category == .browsingHistory }
                if trashedPathsSucceeded.contains(item.path) {
                    results.append(ItemResult(path: item.path, name: item.name, category: .downloadHistory, success: true, message: L("Downloaded files were kept."), bytes: 0))
                } else {
                    results.append(ItemResult(path: item.path, name: item.name, category: .downloadHistory, success: false, skipped: historyResult?.skipped ?? true, message: historyResult?.message, bytes: 0))
                }
            }
            let succeededResults = results.filter { $0.success }
            let clearedSignOutData = succeededResults.contains { $0.category == .cookies || $0.category == .websiteData }
            let outcomeTitle = succeededResults.isEmpty ? L("Nothing was cleared") : L("Browser data cleared")
            let outcomeMessage: String
            if succeededResults.isEmpty {
                outcomeMessage = L("No selected browser data could be cleared. Quit running browsers and try again.")
            } else if clearedSignOutData {
                outcomeMessage = L("Selected browser data was cleared. You may need to sign in to websites again.")
            } else {
                outcomeMessage = L("Selected browser data was cleared.")
            }
            let combined = OperationOutcome(
                title: outcomeTitle,
                message: outcomeMessage,
                results: results,
                bytes: succeededResults.reduce(0) { $0 + $1.bytes },
                freeSpaceBefore: before,
                freeSpaceAfter: FileSafety.freeSpace()
            )
            self.isWorking = false
            self.outcome = combined
            let succeededKeys = Set(succeededResults.map { "\($0.category?.rawValue ?? "")|\($0.path)" })
            if var current = self.report {
                current.items.removeAll { item in
                    let key = "\(item.category.rawValue)|\(item.path)"
                    return succeededKeys.contains(key) || trashedPathsSucceeded.contains(item.path)
                }
                // Refresh fingerprints for sibling items that point to a SQLite database
                // edited in-place (e.g. Chromium History or Firefox places.sqlite) so
                // follow-up actions don't fail FileSafety's .changed check.
                for idx in current.items.indices where mutatedSQLitePaths.contains(current.items[idx].path) {
                    if let refreshed = FileSafety.fingerprint(of: current.items[idx].url) {
                        current.items[idx].fingerprint = refreshed
                        if current.items[idx].category != .downloadHistory {
                            current.items[idx].size = refreshed.size
                        }
                    }
                }
                self.report = current
            }
            if let activeCategory = self.categoryFilter, !self.items.contains(where: { $0.category == activeCategory }) {
                self.categoryFilter = nil
            }
            self.selectedIDs.formIntersection(Set(self.items.map(\.id)))
            self.persistCache()
            self.history.record(module: .privacy, actionKey: "Clear browser data", outcome: combined)
            if combined.successCount > 0 {
                SoundPlayer.playSuccess(enabled: self.settings.soundEnabled, name: self.settings.soundName)
            }
            if combined.failureCount > 0 { self.toast(L("One or more browser files could not be cleared. Quit the browser and try again.")) }
        }
    }

    func openPasswordSettings(_ browser: BrowserKind) {
        switch browser {
        case .safari:
            if !SystemActions.open(browser.passwordURL) {
                if let app = SystemActions.appURL(for: "com.apple.Safari") {
                    NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
                }
                toast(L("Open Safari > Settings > Passwords to review saved credentials."))
            }
        default:
            let opened = SystemActions.openBrowserSettings(bundleID: browser.bundleID, urlString: browser.passwordURL) { [weak self] in
                Task { @MainActor in
                    self?.toast(L("Copied %@ to the clipboard. Paste it into %@.", browser.passwordURL, browser.displayName))
                }
            }
            if !opened {
                toast(L("%@ is not installed.", browser.displayName))
            }
        }
    }

    func openBrowserSettings(_ browser: BrowserKind) {
        let opened = SystemActions.openBrowserSettings(bundleID: browser.bundleID, urlString: browser.extensionsURL) { [weak self] in
            Task { @MainActor in
                self?.toast(L("Copied %@ to the clipboard. Paste it into %@.", browser.extensionsURL, browser.displayName))
            }
        }
        if !opened {
            toast(L("%@ is not installed.", browser.displayName))
        }
    }

    func quitBrowser(_ browser: BrowserKind) {
        _ = SystemActions.quit(bundleID: browser.bundleID)
        toast(L("Quit %@", browser.displayName))
        Task {
            for _ in 0..<6 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if !SystemActions.isRunning(bundleID: browser.bundleID) { break }
            }
            if !self.isScanning {
                self.startScan()
            }
        }
    }

    func toast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if !Task.isCancelled { self.toast = nil }
        }
    }
}
