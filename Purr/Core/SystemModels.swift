import Foundation
import SwiftUI
import AppKit

// MARK: - Power

@MainActor
final class PowerModel: ObservableObject {
    @Published var snapshot: PowerSnapshot?
    @Published var isReading = false
    @Published var errorMessage: String?

    func refresh() async {
        guard !isReading else { return }
        isReading = true
        let result = await Task.detached(priority: .userInitiated) { PowerReader.read() }.value
        snapshot = result
        isReading = false
    }

    func openBatterySettings() { SystemActions.openSettings(.battery) }
    func openEnergySaver() {
        if !SystemActions.open(SystemSettingsPane.energySaver.rawValue) {
            SystemActions.openSettings(.battery)
        }
    }
}

// MARK: - Extensions

@MainActor
final class ExtensionsModel: ObservableObject {
    let settings: AppSettings
    let ignoreList: IgnoreListStore
    private let cacheStore: ScanCacheStore

    @Published var records: [ExtensionRecord] = []
    @Published var notes: [String] = []
    @Published var profiles: [String] = []
    @Published var skipped: [SkippedItem] = []
    @Published var isScanning = false
    @Published var progress: Double = 0
    @Published var phase: String = ""
    @Published var errorMessage: String?
    @Published var toast: String?
    @Published var lastScan: Date?

    private var scanTask: Task<Void, Never>?
    private var cancelFlag = CancelFlag()
    private var toastTask: Task<Void, Never>?

    init(settings: AppSettings, ignoreList: IgnoreListStore, cacheStore: ScanCacheStore = .shared) {
        self.settings = settings
        self.ignoreList = ignoreList
        self.cacheStore = cacheStore
        if let cached = cacheStore.load(CachedExtensionsScan.self, for: .extensions),
           cached.scannedAt >= Date().addingTimeInterval(-ScanCacheStore.defaultMaxAge) {
            records = cached.records
            skipped = cached.skipped
            notes = cached.notes
            profiles = cached.profiles
            lastScan = cached.scannedAt
        }
    }

    func clearCachedResults() {
        records = []
        notes = []
        profiles = []
        skipped = []
        lastScan = nil
    }

    func startScan() {
        scanTask?.cancel()
        scanTask = Task { await runScan() }
    }

    func runScan() async {
        cancelFlag.cancel()
        let flag = CancelFlag()
        cancelFlag = flag
        isScanning = true
        progress = 0
        phase = L("Preparing…")
        let relay = ScanProgressRelay { update in
            Task { @MainActor in
                guard self.cancelFlag === flag, !flag.isCancelled, self.isScanning else { return }
                self.progress = update.fraction
                self.phase = update.message
            }
        }
        let result = await Task.detached(priority: .userInitiated) {
            ExtensionsScanner.scan(progress: { relay.send($0) }, cancelled: { flag.isCancelled })
        }.value
        guard cancelFlag === flag else { return }
        guard !flag.isCancelled else {
            isScanning = false
            phase = L("Scan cancelled")
            return
        }
        records = result.records
        settings.lastScan = Date()
        notes = result.notes
        profiles = result.browserProfiles
        skipped = result.skipped
        isScanning = false
        progress = 1
        phase = L("Scan complete")
        let scannedAt = Date()
        lastScan = scannedAt
        cacheStore.save(
            CachedExtensionsScan(records: records, skipped: skipped, notes: notes, profiles: profiles, scannedAt: scannedAt),
            for: .extensions
        )
    }

    func cancel() {
        guard isScanning else { return }
        cancelFlag.cancel()
        scanTask?.cancel()
        isScanning = false
        phase = L("Scan cancelled")
    }

    func open(_ record: ExtensionRecord) {
        switch record.kind {
        case .system:
            SystemActions.openSettings(.loginItems)
        case .safari:
            if let app = SystemActions.appURL(for: "com.apple.Safari") {
                NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            }
            toast(L("Open Safari > Settings > Extensions to review or disable it."))
        case .chromium:
            let bundle: String
            switch record.host {
            case "Google Chrome Beta": bundle = "com.google.Chrome.beta"
            case "Google Chrome Canary": bundle = "com.google.Chrome.canary"
            case "Brave Browser": bundle = "com.brave.Browser"
            case "Arc": bundle = "company.thebrowser.Browser"
            case "Vivaldi": bundle = "com.vivaldi.Vivaldi"
            case "Microsoft Edge": bundle = "com.microsoft.edgemac"
            case "Opera": bundle = "com.operasoftware.Opera"
            default: bundle = "com.google.Chrome"
            }
            let url = record.managementURL ?? "chrome://extensions"
            let opened = SystemActions.openBrowserSettings(bundleID: bundle, urlString: url) { [weak self] in
                Task { @MainActor in
                    self?.toast(L("Opened %@ and copied %@ to the clipboard.", record.host, url))
                }
            }
            if !opened {
                toast(L("%@ is not installed on this Mac.", record.host))
            }
        case .firefox:
            let bundle = record.host == "Zen Browser" ? "app.zen-browser.zen" : "org.mozilla.firefox"
            let url = record.managementURL ?? "about:addons"
            let opened = SystemActions.openBrowserSettings(bundleID: bundle, urlString: url) { [weak self] in
                Task { @MainActor in
                    self?.toast(L("Opened %@ and copied %@ to the clipboard.", record.host, url))
                }
            }
            if !opened {
                toast(L("%@ is not installed on this Mac.", record.host))
            }
        }
    }

    var firstUnreadable: SkippedItem? { skipped.first { $0.unreadable == true } }

    func openLoginItemsSettings() { SystemActions.openSettings(.loginItems) }

    func toast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if !Task.isCancelled { self.toast = nil }
        }
    }
}

// MARK: - Login items

@MainActor
final class LoginItemsModel: ObservableObject {
    let settings: AppSettings
    let history: HistoryStore
    private let cacheStore: ScanCacheStore

    @Published var records: [LoginRecord] = []
    @Published var notes: [String] = []
    @Published var skipped: [SkippedItem] = []
    @Published var isScanning = false
    @Published var progress: Double = 0
    @Published var phase: String = ""
    @Published var readableBackgroundItems = false
    @Published var backgroundItemsTimedOut = false
    @Published var confirmation: ConfirmationRequest?
    @Published var outcome: OperationOutcome?
    @Published var toast: String?
    @Published var lastScan: Date?

    private var scanTask: Task<Void, Never>?
    private var cancelFlag = CancelFlag()
    private var toastTask: Task<Void, Never>?

    init(settings: AppSettings, history: HistoryStore, cacheStore: ScanCacheStore = .shared) {
        self.settings = settings
        self.history = history
        self.cacheStore = cacheStore
        if let cached = cacheStore.load(CachedLoginItemsScan.self, for: .loginItems),
           cached.scannedAt >= Date().addingTimeInterval(-ScanCacheStore.defaultMaxAge) {
            records = cached.records
            skipped = cached.skipped
            notes = cached.notes
            readableBackgroundItems = cached.readableBackgroundItems
            lastScan = cached.scannedAt
        }
    }

    func clearCachedResults() {
        records = []
        notes = []
        skipped = []
        readableBackgroundItems = false
        backgroundItemsTimedOut = false
        lastScan = nil
    }

    var manageable: [LoginRecord] { records.filter { $0.manageability == .manageable } }
    var background: [LoginRecord] { records.filter { $0.source == .backgroundItem } }

    func startScan() { scanTask = Task { await runScan() } }

    func runScan() async {
        guard !isScanning else { return }
        cancelFlag = CancelFlag()
        isScanning = true
        progress = 0
        phase = L("Preparing…")
        let flag = cancelFlag
        let relay = ScanProgressRelay { update in
            Task { @MainActor in
                guard self.cancelFlag === flag, !flag.isCancelled, self.isScanning else { return }
                self.progress = update.fraction
                self.phase = update.message
            }
        }
        let result = await Task.detached(priority: .userInitiated) {
            LoginItemsScanner.scan(launchAgentsReady: { agents in
                Task { @MainActor in
                    guard self.cancelFlag === flag, !flag.isCancelled, self.isScanning else { return }
                    let existingBackground = self.records.filter { $0.source == .backgroundItem }
                    self.records = agents + existingBackground
                }
            }, progress: { relay.send($0) }, cancelled: { flag.isCancelled })
        }.value
        guard cancelFlag === flag else { return }
        guard !flag.isCancelled else {
            isScanning = false
            phase = L("Scan cancelled")
            return
        }
        records = result.records
        settings.lastScan = Date()
        notes = result.notes
        skipped = result.skipped
        readableBackgroundItems = result.readableBackgroundItems
        backgroundItemsTimedOut = result.backgroundTimedOut
        isScanning = false
        progress = 1
        phase = L("Scan complete")
        let scannedAt = Date()
        lastScan = scannedAt
        cacheStore.save(
            CachedLoginItemsScan(
                records: records,
                skipped: skipped,
                notes: notes,
                readableBackgroundItems: readableBackgroundItems,
                scannedAt: scannedAt
            ),
            for: .loginItems
        )
    }

    func cancel() {
        guard isScanning else { return }
        cancelFlag.cancel()
        scanTask?.cancel()
        isScanning = false
        phase = L("Scan cancelled")
    }

    func requestToggle(_ record: LoginRecord) {
        guard record.manageability == .manageable, let enabled = record.enabled else { return }
        let target = !enabled
        confirmation = ConfirmationRequest(
            title: target ? L("Turn on %@?", record.name) : L("Turn off %@?", record.name),
            message: target
                ? L("This loads the agent now and lets it start at login.")
                : L("This stops the agent now and prevents it from starting at login. You can turn it back on here."),
            actionLabelKey: target ? "Enable" : "Disable",
            isPermanent: false,
            itemCount: 1,
            byteCount: 0,
            items: [],
            action: .toggleLoginItem(id: record.id, enable: target)
        )
    }

    func performConfirmed(_ request: ConfirmationRequest) {
        guard case .toggleLoginItem(let id, let enable) = request.action,
              let record = records.first(where: { $0.id == id }) else { return }
        confirmation = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                LoginItemsScanner.setEnabled(record, enabled: enable)
            }.value
            let itemResult = ItemResult(path: record.path ?? record.identifier, name: record.name, category: .loginItem, success: result.0, skipped: false, message: result.0 ? nil : result.1, bytes: 0)
            let outcome = OperationOutcome(title: result.0 ? L("Login item changed") : L("The action could not be completed."), message: result.1, results: [itemResult], bytes: 0)
            self.outcome = outcome
            self.history.record(module: .loginItems, actionKey: enable ? "Enable" : "Disable", outcome: outcome, movedToTrash: false)
            if result.0 {
                SoundPlayer.playSuccess(enabled: self.settings.soundEnabled, name: self.settings.soundName)
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
            if self.isScanning { self.cancel() }
            await self.runScan()
        }
    }

    func openSystemSettings() { SystemActions.openSettings(.loginItems) }

    func toast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if !Task.isCancelled { self.toast = nil }
        }
    }
}

// MARK: - Permanent delete

@MainActor
final class PermanentDeleteModel: ObservableObject {
    let settings: AppSettings
    let ignoreList: IgnoreListStore
    let history: HistoryStore

    @Published var items: [ScanItem] = []
    @Published var isCalculating = false
    @Published var isWorking = false
    @Published var confirmation: ConfirmationRequest?
    @Published var outcome: OperationOutcome?
    @Published var toast: String?
    @Published var refusals: [String] = []
    @Published var lastScan: Date?

    private var toastTask: Task<Void, Never>?
    private var calculatingCount = 0
    private var clearGeneration = 0

    init(settings: AppSettings, ignoreList: IgnoreListStore? = nil, history: HistoryStore) {
        self.settings = settings
        self.ignoreList = ignoreList ?? IgnoreListStore()
        self.history = history
    }

    var totalBytes: Int64 { items.reduce(0) { $0 + $1.size } }

    func add(urls: [URL]) {
        var seen = Set(items.map { FileSafety.canonicalPathPreservingLastComponent($0.url.standardizedFileURL.path) })
        var unique: [URL] = []
        for url in urls {
            let standardized = url.standardizedFileURL
            let canonical = FileSafety.canonicalPathPreservingLastComponent(standardized.path)
            if seen.insert(canonical).inserted {
                unique.append(standardized)
            }
        }
        guard !unique.isEmpty else { return }
        let generation = clearGeneration
        let ignored = ignoreList.paths
        calculatingCount += 1
        isCalculating = true
        Task {
            let processed = await Task.detached(priority: .userInitiated) { () -> ([ScanItem], [String], String?) in
                var accepted: [ScanItem] = []
                var refused: [String] = []
                var firstReason: String?
                for standardized in unique {
                    let itemCanonical = FileSafety.canonicalPathPreservingLastComponent(standardized.path)
                    let isLink = FileSafety.isSymbolicLink(standardized)
                    let isIgnored = ignored.contains { entry in
                        let expanded = (entry as NSString).expandingTildeInPath
                        let normalized = FileSafety.canonicalPath(expanded)
                        let blocksChild = !isLink && (FileSafety.isInsideCaseInsensitive(normalized, root: itemCanonical) || FileSafety.isInsideCaseInsensitive(expanded, root: standardized.path))
                        return FileSafety.isInsideCaseInsensitive(itemCanonical, root: normalized) || FileSafety.isInsideCaseInsensitive(standardized.path, root: expanded) || blocksChild
                    }
                    if isIgnored {
                        let reason = L("This folder is on the ignore list.")
                        if firstReason == nil { firstReason = reason }
                        refused.append("\(PathDisplay.short(standardized.path)) — \(reason)")
                        continue
                    }
                    if !FileSafety.isPathAllowed(standardized, scope: .permanentDelete) {
                        let reason = L("This location is protected")
                        if firstReason == nil { firstReason = reason }
                        refused.append("\(PathDisplay.short(standardized.path)) — \(reason)")
                        continue
                    }
                    if isLink {
                        let info = FileSafety.lstatInfo(standardized)
                        var item = ScanItem.make(
                            url: standardized,
                            category: .largeFile,
                            size: info.size,
                            fingerprint: FileFingerprint(size: info.size, modified: info.modified, isDirectory: false),
                            location: PathDisplay.short(standardized.deletingLastPathComponent().path),
                            detail: L("Symbolic links are removed as links. Their targets are never followed."),
                            scope: .permanentDelete
                        )
                        item.name = standardized.lastPathComponent
                        accepted.append(item)
                        continue
                    }
                    guard let fingerprint = FileSafety.fingerprint(of: standardized) else {
                        let reason = L("Permission denied")
                        if firstReason == nil { firstReason = reason }
                        refused.append("\(PathDisplay.short(standardized.path)) — \(reason)")
                        continue
                    }
                    var item = ScanItem.make(
                        url: standardized,
                        category: .largeFile,
                        size: fingerprint.size,
                        fingerprint: fingerprint,
                        location: PathDisplay.short(standardized.deletingLastPathComponent().path),
                        detail: fingerprint.isDirectory ? L("Folders are removed with their contents.") : nil,
                        scope: .permanentDelete
                    )
                    item.name = standardized.lastPathComponent
                    accepted.append(item)
                }
                return (accepted, refused, firstReason)
            }.value
            self.calculatingCount = max(0, self.calculatingCount - 1)
            self.isCalculating = self.calculatingCount > 0
            guard generation == self.clearGeneration else { return }
            let sortedCandidates = processed.0.sorted { $0.path.count < $1.path.count }
            for candidate in sortedCandidates {
                let candidateCanon = FileSafety.canonicalPathPreservingLastComponent(candidate.url.standardizedFileURL.path)
                let alreadyCovered = self.items.contains { existing in
                    guard !FileSafety.isSymbolicLink(existing.url) else { return existing.id == candidate.id }
                    let existingCanon = FileSafety.canonicalPathPreservingLastComponent(existing.url.standardizedFileURL.path)
                    return FileSafety.isInsideCaseInsensitive(candidateCanon, root: existingCanon)
                }
                if alreadyCovered { continue }
                if !FileSafety.isSymbolicLink(candidate.url) {
                    self.items.removeAll { existing in
                        let existingCanon = FileSafety.canonicalPathPreservingLastComponent(existing.url.standardizedFileURL.path)
                        return existingCanon.lowercased() != candidateCanon.lowercased()
                            && FileSafety.isInsideCaseInsensitive(existingCanon, root: candidateCanon)
                    }
                }
                if !self.items.contains(where: { $0.id == candidate.id }) {
                    self.items.append(candidate)
                }
            }
            for line in processed.1 where !self.refusals.contains(line) {
                self.refusals.append(line)
            }
            if let reason = processed.2 { self.toast(reason) }
        }
    }

    func remove(_ item: ScanItem) {
        items.removeAll { $0.id == item.id }
    }

    func clear() {
        clearGeneration += 1
        items = []
        refusals = []
    }

    func requestDelete() {
        guard !items.isEmpty else {
            toast(L("No files were chosen."))
            return
        }
        let typing = L10n.languageCode == "nl" ? "VERWIJDER" : "DELETE"
        confirmation = ConfirmationRequest(
            title: items.count == 1 ? L("Permanently delete 1 item?") : L("Permanently delete %d items?", items.count),
            message: L("These paths will be erased immediately. There is no Trash and no undo."),
            actionLabelKey: "Delete Permanently",
            isPermanent: true,
            requiresTyping: typing,
            itemCount: items.count,
            byteCount: totalBytes,
            items: items,
            action: .permanentDelete
        )
    }

    func performConfirmed(_ request: ConfirmationRequest) {
        guard case .permanentDelete = request.action, !isWorking else { return }
        confirmation = nil
        isWorking = true
        let chosen = request.items
        let ignored = ignoreList.paths
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                FileSafety.permanentlyDelete(chosen, ignoreList: ignored)
            }.value
            self.isWorking = false
            self.outcome = outcome
            let succeeded = Set(outcome.results.filter { $0.success }.map { $0.path })
            self.items.removeAll { succeeded.contains($0.path) }
            if self.items.isEmpty { self.refusals = [] }
            self.history.record(module: .permanentDelete, actionKey: "Permanent Delete", outcome: outcome, movedToTrash: false)
            if outcome.successCount > 0 {
                SoundPlayer.playSuccess(enabled: self.settings.soundEnabled, name: self.settings.soundName)
            }
            if outcome.failureCount > 0 { self.toast(L("Some items could not be deleted")) }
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
