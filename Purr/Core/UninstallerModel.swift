import Foundation
import SwiftUI
import AppKit

@MainActor
final class UninstallerModel: ObservableObject {
    let settings: AppSettings
    let ignoreList: IgnoreListStore
    let history: HistoryStore

    @Published var apps: [AppRecord] = []
    @Published var skipped: [SkippedItem] = []
    @Published var notes: [String] = []
    @Published var isScanning = false
    @Published var isWorking = false
    @Published var progress: Double = 0
    @Published var phase: String = ""
    @Published var selectedAppIDs: Set<String> = []
    @Published var showReview = false
    @Published var reviewApps: [AppRecord] = []
    @Published var reviewAssociations: [ScanItem] = []
    @Published var reviewAppIDs: Set<String> = []
    @Published var reviewAssociationIDs: Set<String> = []
    @Published var confirmation: ConfirmationRequest?
    @Published var outcome: OperationOutcome?
    @Published var toast: String?
    @Published var errorMessage: String?
    @Published var appFolders: [String] = []
    @Published var leftoverReport: ScanReport?
    @Published var leftoverSelectedIDs: Set<String> = []
    @Published var deepScanLeftovers = false
    @Published var showLeftovers = false {
        didSet { if showLeftovers { leftoverSelectedIDs = [] } }
    }
    @Published var isScanningLeftovers = false
    @Published var leftoverProgress: Double = 0
    @Published var leftoverPhase = ""
    @Published var lastScan: Date?

    private var scanTask: Task<Void, Never>?
    private var leftoverTask: Task<Void, Never>?
    private var cancelFlag = CancelFlag()
    private var leftoverCancelFlag = CancelFlag()
    private var toastTask: Task<Void, Never>?

    init(settings: AppSettings, ignoreList: IgnoreListStore, history: HistoryStore) {
        self.settings = settings
        self.ignoreList = ignoreList
        self.history = history
        self.appFolders = settings.extraAppFolders
    }

    var runningApps: [AppRecord] { apps.filter { $0.isRunning && isSelectable($0) } }
    var selectedRunningApps: [AppRecord] { selectedApps.filter { $0.isRunning && isSelectable($0) } }
    var selectedApps: [AppRecord] { apps.filter { selectedAppIDs.contains($0.id) } }
    var selectedBytes: Int64 { selectedApps.reduce(0) { $0 + $1.size } }
    var availableApps: [AppRecord] { apps.filter { !$0.isSystem && $0.accessError == nil } }

    func isSelectable(_ app: AppRecord) -> Bool {
        !app.isSystem && app.accessError == nil
    }

    func toggle(_ app: AppRecord) {
        guard isSelectable(app) else { return }
        if selectedAppIDs.contains(app.id) { selectedAppIDs.remove(app.id) } else { selectedAppIDs.insert(app.id) }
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
        errorMessage = nil
        let extra = appFolders
        let ignore = ignoreList.paths
        let relay = ScanProgressRelay { update in
            Task { @MainActor in
                guard !flag.isCancelled else { return }
                self.progress = max(0.01, min(0.99, update.fraction))
                self.phase = update.message
            }
        }
        let result = await Task.detached(priority: .userInitiated) {
            UninstallerScanner.scan(extraFolders: extra, ignoreList: ignore, progress: { relay.send($0) }, cancelled: { flag.isCancelled })
        }.value
        // A newer run replaced this one; it owns the state now.
        guard flag === cancelFlag else { return }
        guard !flag.isCancelled else {
            isScanning = false
            phase = L("Scan cancelled")
            toast(L("Scan cancelled"))
            return
        }
        apps = result.apps
        settings.lastScan = Date()
        skipped = result.skipped
        notes = result.notes
        selectedAppIDs = selectedAppIDs.intersection(Set(apps.filter { isSelectable($0) }.map { $0.id }))
        isScanning = false
        progress = 1
        phase = L("Scan complete")
        lastScan = Date()
    }

    func cancel() {
        guard isScanning else { return }
        cancelFlag.cancel()
        scanTask?.cancel()
        isScanning = false
        phase = L("Scan cancelled")
        toast(L("Scan cancelled"))
    }

    func beginReview() {
        let chosen = selectedApps
        guard !chosen.isEmpty else {
            toast(L("Nothing is selected. Tick one or more apps, then review."))
            return
        }
        reviewApps = chosen
        reviewAppIDs = Set(chosen.map { $0.id })
        var associations: [ScanItem] = []
        var seenAssocIDs = Set<String>()
        var preSelected = Set<String>()
        for app in chosen {
            for item in app.associations {
                if seenAssocIDs.insert(item.id).inserted {
                    associations.append(item)
                }
                if !item.isAppData { preSelected.insert(item.id) }
            }
        }
        reviewAssociations = associations
        reviewAssociationIDs = preSelected
        showReview = true
    }

    func toggleReviewApp(_ app: AppRecord) {
        if reviewAppIDs.contains(app.id) {
            reviewAppIDs.remove(app.id)
            let remainingBundleIDs = Set(reviewApps.filter { reviewAppIDs.contains($0.id) }.map(\.bundleID))
            if !remainingBundleIDs.contains(app.bundleID) {
                for item in reviewAssociations where item.bundleID == app.bundleID {
                    reviewAssociationIDs.remove(item.id)
                }
            }
        } else {
            reviewAppIDs.insert(app.id)
        }
    }

    func toggleReviewAssociation(_ item: ScanItem) {
        guard let bundleID = item.bundleID,
              reviewApps.contains(where: { $0.bundleID == bundleID && reviewAppIDs.contains($0.id) }) else { return }
        if reviewAssociationIDs.contains(item.id) { reviewAssociationIDs.remove(item.id) } else { reviewAssociationIDs.insert(item.id) }
    }

    var allReviewSelected: Bool {
        let appIDs = Set(reviewApps.map(\.id))
        let activeBundleIDs = Set(reviewApps.filter { reviewAppIDs.contains($0.id) }.map(\.bundleID))
        let associationIDs = Set(reviewAssociations.filter { item in
            item.bundleID.map { activeBundleIDs.contains($0) } ?? false
        }.map(\.id))
        return !appIDs.isEmpty
            && appIDs.isSubset(of: reviewAppIDs)
            && associationIDs.isSubset(of: reviewAssociationIDs)
    }

    func selectAllReview() {
        reviewAppIDs = Set(reviewApps.map(\.id))
        selectAllAssociations(includeData: true)
    }

    func deselectAllReview() {
        reviewAppIDs.removeAll()
        reviewAssociationIDs.removeAll()
    }

    func selectAllAssociations(includeData: Bool) {
        let activeBundleIDs = Set(reviewApps.filter { reviewAppIDs.contains($0.id) }.map(\.bundleID))
        reviewAssociationIDs = Set(reviewAssociations.filter { item in
            (includeData || !item.isAppData) && (item.bundleID.map { activeBundleIDs.contains($0) } ?? false)
        }.map { $0.id })
    }

    func requestRemoval() {
        let chosenApps = reviewApps.filter { reviewAppIDs.contains($0.id) }
        guard !chosenApps.isEmpty else {
            toast(L("Select the app and the associated items you want to remove."))
            return
        }
        let chosenBundleIDs = Set(chosenApps.map(\.bundleID))
        var appItems: [ScanItem] = []
        for app in chosenApps {
            if let item = appItem(app) { appItems.append(item) }
        }
        let assocItems = reviewAssociations.filter { item in
            reviewAssociationIDs.contains(item.id) && (item.bundleID.map { chosenBundleIDs.contains($0) } ?? false)
        }
        let items = appItems + assocItems
        let bytes = items.reduce(0) { $0 + $1.size }
        let running = chosenApps.filter { $0.isRunning }
        var message = L("The apps and the items you selected will be moved to the Trash. Shared containers and files that do not exactly match an app's bundle identifier are left in place.")
        if !running.isEmpty {
            message += "\n\n" + L("Running apps will be asked to quit first. If an app does not quit, it and its files will be skipped.")
        }
        let confirmTitle: String
        if assocItems.isEmpty {
            confirmTitle = appItems.count == 1 ? L("Remove 1 app?") : L("Remove %d apps?", appItems.count)
        } else if appItems.count == 1 && assocItems.count == 1 {
            confirmTitle = L("Remove 1 app and 1 associated item?")
        } else if appItems.count == 1 {
            confirmTitle = L("Remove 1 app and %d associated items?", assocItems.count)
        } else if assocItems.count == 1 {
            confirmTitle = L("Remove %d apps and 1 associated item?", appItems.count)
        } else {
            confirmTitle = L("Remove %d apps and %d associated items?", appItems.count, assocItems.count)
        }
        confirmation = ConfirmationRequest(
            title: confirmTitle,
            message: message,
            actionLabelKey: "Remove",
            isPermanent: false,
            itemCount: items.count,
            byteCount: bytes,
            items: items,
            action: .removeApps
        )
    }

    func appItem(_ app: AppRecord) -> ScanItem? {
        guard let fingerprint = app.fingerprint else { return nil }
        var item = ScanItem.make(
            url: app.bundleURL,
            category: .app,
            size: app.size,
            fingerprint: fingerprint,
            location: app.source,
            detail: L("Version %@ · %@", app.version, app.bundleID),
            evidence: [L("Exact identifier match"), app.bundleID],
            bundleID: app.bundleID,
            appName: app.name,
            scope: .uninstaller
        )
        item.isRunningApp = app.isRunning
        return item
    }

    func performConfirmed(_ request: ConfirmationRequest) {
        guard !isWorking, case .removeApps = request.action else { return }
        confirmation = nil
        let roots = UninstallerScanner.roots(extraFolders: appFolders) + reviewApps.map { $0.bundleURL.deletingLastPathComponent() }
        let ignore = ignoreList.paths
        let chosenApps = reviewApps.filter { reviewAppIDs.contains($0.id) }
        isWorking = true
        Task {
            // Check now, not the flag captured at scan time.
            let runningApps = chosenApps.filter { SystemActions.isRunning(appAt: $0.bundleURL) || SystemActions.isRunning(bundleID: $0.bundleID) }
            for app in runningApps {
                _ = SystemActions.quit(bundleID: app.bundleID)
            }
            if !runningApps.isEmpty {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }
            // An app that is still running keeps its bundle and all of its files.
            let stillRunning = Set(runningApps.filter { SystemActions.isRunning(appAt: $0.bundleURL) || SystemActions.isRunning(bundleID: $0.bundleID) }.map { $0.bundleID })
            let movable = request.items.filter { item in
                guard let id = item.bundleID else { return true }
                return !stillRunning.contains(id)
            }
            let held = request.items.filter { item in
                guard let id = item.bundleID else { return false }
                return stillRunning.contains(id)
            }.map { ItemResult(path: $0.path, name: $0.name, category: $0.category, success: false, skipped: true, message: SafetyError.running.localizedDescription, bytes: 0) }
            var outcome = await Task.detached(priority: .userInitiated) {
                for item in movable where item.category == .appLaunchAgent {
                    if FileSafety.validate(item, scope: .uninstaller, extraRoots: roots, ignoreList: ignore) == nil {
                        LoginItemsScanner.unloadUserLaunchAgent(at: item.url)
                    }
                }
                return FileSafety.moveToTrash(movable, scope: .uninstaller, extraRoots: roots, ignoreList: ignore)
            }.value
            outcome.results += held
            self.isWorking = false
            self.outcome = outcome
            let succeeded = Set(outcome.results.filter { $0.success }.map { $0.path })
            self.apps.removeAll { app in succeeded.contains(app.bundleURL.path) }
            self.selectedAppIDs.formIntersection(Set(self.apps.map(\.id)))
            for index in self.apps.indices {
                self.apps[index].associations.removeAll { succeeded.contains($0.path) }
            }
            self.reviewApps.removeAll { succeeded.contains($0.bundleURL.path) }
            self.reviewAssociations.removeAll { succeeded.contains($0.path) }
            self.reviewAppIDs = self.reviewAppIDs.filter { id in self.reviewApps.contains(where: { $0.id == id }) }
            self.reviewAssociationIDs = self.reviewAssociationIDs.filter { id in self.reviewAssociations.contains(where: { $0.id == id }) }
            if self.reviewApps.isEmpty { self.showReview = false }
            self.history.record(module: .uninstaller, actionKey: "Remove apps", outcome: outcome)
            if outcome.successCount > 0 {
                SoundPlayer.playSuccess(enabled: self.settings.soundEnabled, name: self.settings.soundName)
            }
            if outcome.failureCount > 0 { self.toast(L("Some items could not be removed")) }
        }
    }

    func apps(matching query: String) -> [AppRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.bundleID.localizedCaseInsensitiveContains(q)
                || $0.version.localizedCaseInsensitiveContains(q)
                || $0.bundleURL.path.localizedCaseInsensitiveContains(q)
        }
    }

    func selectableApps(in apps: [AppRecord]) -> [AppRecord] {
        apps.filter { isSelectable($0) }
    }

    func selectAllApps(_ apps: [AppRecord]? = nil) {
        let pool = apps ?? availableApps
        selectedAppIDs.formUnion(pool.filter { isSelectable($0) }.map(\.id))
    }

    func deselectVisibleApps(_ apps: [AppRecord]) {
        selectedAppIDs.subtract(apps.filter { isSelectable($0) }.map(\.id))
    }

    func selectAllApps(query: String) {
        selectedAppIDs.formUnion(selectableApps(in: apps(matching: query)).map(\.id))
    }

    func deselectVisibleApps(query: String) {
        selectedAppIDs.subtract(selectableApps(in: apps(matching: query)).map(\.id))
    }

    func cancelLeftoverScan() {
        guard isScanningLeftovers else { return }
        leftoverCancelFlag.cancel()
        leftoverTask?.cancel()
        isScanningLeftovers = false
        leftoverPhase = L("Scan cancelled")
    }

    func quitApp(_ app: AppRecord) {
        guard isSelectable(app) else { return }
        _ = SystemActions.quit(bundleID: app.bundleID)
        toast(L("Quit App"))
        Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            let stillRunning = SystemActions.isRunning(appAt: app.bundleURL) || SystemActions.isRunning(bundleID: app.bundleID)
            if let idx = self.apps.firstIndex(where: { $0.id == app.id }) {
                self.apps[idx].isRunning = stillRunning
            }
            if let idx = self.reviewApps.firstIndex(where: { $0.id == app.id }) {
                self.reviewApps[idx].isRunning = stillRunning
            }
        }
    }

    func removeAssociation(_ item: ScanItem) {
        let root = FileSafety.canonicalPathPreservingLastComponent(item.url.standardizedFileURL.path)
        var removedIDs = Set<String>()
        for index in apps.indices {
            let matched = apps[index].associations.filter { candidate in
                candidate.id == item.id || FileSafety.isInsideCaseInsensitive(
                    FileSafety.canonicalPathPreservingLastComponent(candidate.url.standardizedFileURL.path),
                    root: root
                )
            }
            removedIDs.formUnion(matched.map(\.id))
            apps[index].associations.removeAll { removedIDs.contains($0.id) }
        }
        let reviewMatched = reviewAssociations.filter { candidate in
            candidate.id == item.id || FileSafety.isInsideCaseInsensitive(
                FileSafety.canonicalPathPreservingLastComponent(candidate.url.standardizedFileURL.path),
                root: root
            )
        }
        removedIDs.formUnion(reviewMatched.map(\.id))
        reviewAssociations.removeAll { removedIDs.contains($0.id) }
        reviewAssociationIDs.subtract(removedIDs)
    }

    func removeFromLeftovers(_ item: ScanItem) {
        guard var current = leftoverReport else { return }
        let root = FileSafety.canonicalPathPreservingLastComponent(item.url.standardizedFileURL.path)
        let removedIDs = Set(current.items.filter { candidate in
            candidate.id == item.id || FileSafety.isInsideCaseInsensitive(FileSafety.canonicalPathPreservingLastComponent(candidate.url.standardizedFileURL.path), root: root)
        }.map(\.id))
        current.items.removeAll { removedIDs.contains($0.id) }
        leftoverReport = current
        leftoverSelectedIDs.subtract(removedIDs)
    }

    func quitRunningApps() {
        let targets = selectedRunningApps
        guard !targets.isEmpty else { return }
        for app in targets { _ = SystemActions.quit(bundleID: app.bundleID) }
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            startScan()
        }
    }

    func openVendorUninstaller(_ app: AppRecord) {
        guard let url = app.vendorUninstaller else { return }
        SystemActions.openVendorUninstaller(url)
        toast(L("This app includes its own uninstaller. Use it, then rescan."))
    }

    func addAppFolder(_ url: URL) {
        let path = url.standardizedFileURL.path
        if !settings.extraAppFolders.contains(path) {
            settings.extraAppFolders.append(path)
        }
        appFolders = settings.extraAppFolders
        startScan()
    }

    func removeAppFolder(_ path: String) {
        settings.extraAppFolders.removeAll { $0 == path }
        appFolders = settings.extraAppFolders
        startScan()
    }

    // MARK: Leftovers

    var leftoverItems: [ScanItem] { leftoverReport?.items ?? [] }

    var allLeftoversSelected: Bool {
        let ids = Set(leftoverItems.map(\.id))
        return !ids.isEmpty && ids.isSubset(of: leftoverSelectedIDs)
    }

    func selectAllLeftovers() {
        guard !isScanningLeftovers else { return }
        leftoverSelectedIDs = Set(leftoverItems.map(\.id))
    }

    func deselectAllLeftovers() {
        leftoverSelectedIDs.removeAll()
    }

    func toggleAllLeftovers() {
        guard !isScanningLeftovers else { return }
        if allLeftoversSelected {
            deselectAllLeftovers()
        } else {
            selectAllLeftovers()
        }
    }

    func setDeepScanLeftovers(_ enabled: Bool) {
        guard deepScanLeftovers != enabled else { return }
        deepScanLeftovers = enabled
        leftoverSelectedIDs = []
        if leftoverReport != nil {
            startLeftoverScan()
        }
    }

    func startLeftoverScan() {
        leftoverTask?.cancel()
        leftoverSelectedIDs = []
        leftoverTask = Task {
            isScanningLeftovers = true
            leftoverProgress = 0
            leftoverPhase = L("Preparing…")
            let ignore = ignoreList.paths
            let extra = appFolders
            let deep = deepScanLeftovers
            leftoverCancelFlag.cancel()
            let flag = CancelFlag()
            leftoverCancelFlag = flag
            let relay = ScanProgressRelay { update in
                Task { @MainActor in
                    guard self.leftoverCancelFlag === flag, !flag.isCancelled, self.isScanningLeftovers else { return }
                    self.leftoverProgress = update.fraction
                    self.leftoverPhase = update.message
                }
            }
            let report = await Task.detached(priority: .userInitiated) {
                UninstallerScanner.scanRemovedAppLeftovers(extraFolders: extra, deepScan: deep, ignoreList: ignore, progress: { relay.send($0) }, cancelled: { flag.isCancelled })
            }.value
            guard flag === leftoverCancelFlag else { return }
            guard !flag.isCancelled else {
                isScanningLeftovers = false
                leftoverPhase = L("Scan cancelled")
                return
            }
            isScanningLeftovers = false
            leftoverProgress = 1
            leftoverReport = report
            leftoverSelectedIDs = []
        }
    }

    func requestLeftoverRemoval() {
        guard !isScanningLeftovers else { return }
        guard let report = leftoverReport else { return }
        let chosen = report.items.filter { leftoverSelectedIDs.contains($0.id) }
        guard !chosen.isEmpty else {
            toast(L("Select at least one item first."))
            return
        }
        let includesDeep = chosen.contains { $0.isDeepScanCandidate }
        let message = includesDeep
            ? L("Selected items, including Deep scan candidates, will be moved to the Trash so you can put them back if an app still needs them.")
            : L("These items will be moved to the Trash. You can restore them from the Trash until you empty it.")
        confirmation = ConfirmationRequest(
            title: chosen.count == 1 ? L("Move 1 item to the Trash?") : L("Move %d items to the Trash?", chosen.count),
            message: message,
            actionLabelKey: "Move to Trash",
            isPermanent: false,
            itemCount: chosen.count,
            byteCount: chosen.reduce(0) { $0 + $1.size },
            items: chosen,
            action: .moveSelectedToTrash
        )
    }

    func performLeftoverRemoval(_ request: ConfirmationRequest) {
        guard !isWorking else { return }
        confirmation = nil
        isWorking = true
        let ignore = ignoreList.paths
        let roots = UninstallerScanner.roots(extraFolders: appFolders)
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                FileSafety.moveToTrash(request.items, scope: .maintenance, extraRoots: roots, ignoreList: ignore)
            }.value
            self.isWorking = false
            self.outcome = outcome
            let succeeded = Set(outcome.results.filter { $0.success }.map { $0.path })
            if var report = self.leftoverReport {
                report.items.removeAll { succeeded.contains($0.path) }
                self.leftoverReport = report
            }
            self.leftoverSelectedIDs = []
            self.history.record(module: .uninstaller, actionKey: "Leftovers from removed apps", outcome: outcome)
            if outcome.successCount > 0 {
                SoundPlayer.playSuccess(enabled: self.settings.soundEnabled, name: self.settings.soundName)
            }
            if outcome.failureCount > 0 { self.toast(L("Some items could not be removed")) }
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
