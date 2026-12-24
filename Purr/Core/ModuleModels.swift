import Foundation
import SwiftUI

// MARK: - Cancellation and progress

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func reset() { lock.lock(); value = false; lock.unlock() }
    func cancel() { lock.lock(); value = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

// MARK: - Base scan module

@MainActor
class BaseScanModel: ObservableObject {
    typealias ScanClosure = @Sendable ([String], @escaping @Sendable (ScanProgress) -> Void, @escaping @Sendable () -> Bool) -> ScanReport

    let module: ModuleID
    let settings: AppSettings
    let ignoreList: IgnoreListStore
    let history: HistoryStore

    @Published var report: ScanReport?
    @Published var isScanning = false
    @Published var isWorking = false
    @Published var progress: Double = 0
    @Published var phase: String = ""
    @Published var selectedIDs: Set<String> = []
    @Published var confirmation: ConfirmationRequest?
    @Published var outcome: OperationOutcome?
    @Published var toast: String?
    @Published var showSkipped = false
    @Published var errorMessage: String?

    var extraRoots: [URL] = []
    var defaultActionScope: ActionScope = .none
    var actionTitleKey = "Move to Trash"
    var scanTask: Task<Void, Never>?
    var cancelFlag = CancelFlag()
    private var toastTask: Task<Void, Never>?

    init(module: ModuleID, settings: AppSettings, ignoreList: IgnoreListStore, history: HistoryStore) {
        self.module = module
        self.settings = settings
        self.ignoreList = ignoreList
        self.history = history
    }

    func makeScanClosure() -> ScanClosure {
        { _, _, _ in ScanReport.empty() }
    }

    var items: [ScanItem] { report?.items ?? [] }
    var skipped: [SkippedItem] { report?.skipped ?? [] }

    var estimatedBytes: Int64 {
        items.filter { ($0.category != .trash || $0.isExternal) && !$0.isInformational && !$0.isProtected && !$0.isDeepScanCandidate }
            .reduce(0) { $0 + $1.size }
    }

    var trashItems: [ScanItem] { items.filter { $0.category == .trash } }
    var trashBytes: Int64 { trashItems.reduce(0) { $0 + $1.size } }

    func isSelectable(_ item: ScanItem) -> Bool {
        !item.isInformational && !item.isProtected && (item.category != .trash || item.isExternal)
    }

    func selectedItems() -> [ScanItem] {
        items.filter { selectedIDs.contains($0.id) && isSelectable($0) }
    }

    func filteredItems(query: String) -> [ScanItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items.filter { item in
            item.name.localizedCaseInsensitiveContains(trimmed)
                || item.path.localizedCaseInsensitiveContains(trimmed)
                || item.category.title.localizedCaseInsensitiveContains(trimmed)
                || item.location.localizedCaseInsensitiveContains(trimmed)
                || (item.detail ?? "").localizedCaseInsensitiveContains(trimmed)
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
        errorMessage = nil
        let closure = makeScanClosure()
        let ignore = ignoreList.paths
        let started = Date()
        let result = await Task.detached(priority: .userInitiated) { () -> ScanReport in
            closure(ignore, { update in
                Task { @MainActor in
                    guard !flag.isCancelled else { return }
                    self.progress = max(0.01, min(0.99, update.fraction))
                    self.phase = update.message
                }
            }, { flag.isCancelled })
        }.value
        // A newer run replaced this one; it owns the state now.
        guard flag === cancelFlag else { return }
        guard !flag.isCancelled else {
            isScanning = false
            phase = L("Scan cancelled")
            progress = 0
            toast(L("Scan cancelled"))
            return
        }
        var final = result
        if final.duration == 0 { final.duration = Date().timeIntervalSince(started) }
        report = final
        settings.lastScan = final.scannedAt
        selectedIDs = []
        // Let a module finish any narrowly automatic follow-up work before the
        // scan counts as complete. Optimize does the same inside its own scan.
        await didFinishScan(final)
        guard flag === cancelFlag, !flag.isCancelled else { return }
        isScanning = false
        progress = 1
        phase = L("Scan complete")
    }

    func didFinishScan(_ report: ScanReport) async {}

    func cancel() {
        guard isScanning else { return }
        cancelFlag.cancel()
        scanTask?.cancel()
        isScanning = false
        phase = L("Scan cancelled")
        progress = 0
        toast(L("Scan cancelled"))
    }

    func toggle(_ item: ScanItem) {
        guard isSelectable(item) else { return }
        if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
    }

    func selectableItems(query: String) -> [ScanItem] {
        filteredItems(query: query).filter { isSelectable($0) }
    }

    func selectAll(query: String) {
        selectedIDs.formUnion(selectableItems(query: query).map(\.id))
    }

    func deselectVisible(query: String) {
        selectedIDs.subtract(selectableItems(query: query).map(\.id))
    }

    func deselectAll() {
        selectedIDs = []
    }

    func requestRemoveSelected(title: String? = nil, message: String? = nil, label: String? = nil) {
        let chosen = selectedItems()
        guard !chosen.isEmpty else {
            toast(L("Select at least one item first."))
            return
        }
        presentTrashConfirmation(items: chosen, title: title, message: message, label: label)
    }

    func presentTrashConfirmation(items chosen: [ScanItem], title: String? = nil, message: String? = nil, label: String? = nil) {
        let bytes = chosen.reduce(0) { $0 + $1.size }
        let defaultTitle = chosen.count == 1
            ? L("Move 1 item to the Trash?")
            : L("Move %d items to the Trash?", chosen.count)
        confirmation = ConfirmationRequest(
            title: title ?? defaultTitle,
            message: message ?? L("These items will be moved to the Trash. You can restore them from the Trash until you empty it."),
            actionLabelKey: label ?? "Move to Trash",
            isPermanent: false,
            itemCount: chosen.count,
            byteCount: bytes,
            items: chosen,
            action: .moveSelectedToTrash
        )
    }

    func performConfirmed(_ request: ConfirmationRequest) {
        guard !isWorking else { return }
        confirmation = nil
        guard case .moveSelectedToTrash = request.action else { return }
        isWorking = true
        let scope = defaultActionScope
        let roots = extraRoots
        let ignore = ignoreList.paths
        let items = request.items
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                for item in items where item.category == .invalidLaunchAgent || item.category == .appLaunchAgent {
                    let itemScope: ActionScope = item.scope == .none ? scope : item.scope
                    if FileSafety.validate(item, scope: itemScope, extraRoots: roots, ignoreList: ignore) == nil {
                        LoginItemsScanner.unloadUserLaunchAgent(at: item.url)
                    }
                }
                return FileSafety.moveToTrash(items, scope: scope, extraRoots: roots, ignoreList: ignore)
            }.value
            self.isWorking = false
            self.apply(outcome, actionKey: request.actionLabelKey)
        }
    }

    func apply(_ outcome: OperationOutcome, actionKey: String, movedToTrash: Bool = true) {
        self.outcome = outcome
        let succeededPaths = Set(outcome.results.filter { $0.success }.map { $0.path })
        let succeededIDs = Set(items.filter { succeededPaths.contains($0.path) }.map { $0.id })
        if var current = report {
            current.items.removeAll { succeededPaths.contains($0.path) }
            report = current
        }
        selectedIDs.subtract(succeededIDs)
        history.record(module: module, actionKey: actionKey, outcome: outcome, movedToTrash: movedToTrash)
        if outcome.successCount > 0 {
            SoundPlayer.playSuccess(enabled: settings.soundEnabled, name: settings.soundName)
        }
        if outcome.failureCount > 0 {
            toast(L("Some items could not be removed"))
        }
    }

    func toast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if !Task.isCancelled { toast = nil }
        }
    }

    var lastScan: Date? { report?.scannedAt }
    var hasResults: Bool { report != nil }
}

// MARK: - Disk cleanup

final class DiskCleanupModel: BaseScanModel {
    enum Mode: String { case cleanup, largeFiles, spaceMap, external }

    @Published var mode: Mode = .cleanup
    @Published var externalVolume: VolumeInfo?
    @Published var largeFileRoot: URL?
    @Published var minimumSizeMB: Int64 = 100
    @Published var largeFileIncludeLibrary = false
    @Published var largeFileType: LargeFileType = .all
    @Published var largeFileAge: LargeFileAge = .any
    @Published var largeFileSort: LargeFileSort = .largest
    @Published var driveChoices: [VolumeInfo] = []

    // Space Map state
    @Published var spaceMapRoot: URL = AppPaths.home
    @Published var spaceMapNode: DiskMapNode?
    @Published var spaceMapTruncated = false
    @Published var spaceMapSkipped: [SkippedItem] = []

    override init(module: ModuleID = .disk, settings: AppSettings, ignoreList: IgnoreListStore, history: HistoryStore) {
        super.init(module: module, settings: settings, ignoreList: ignoreList, history: history)
        defaultActionScope = .diskCleanup
        actionTitleKey = "Remove selected"
        minimumSizeMB = Int64(settings.largeFileThresholdMB)
        driveChoices = FileSafety.volumes().filter { $0.isExternal || $0.isRemovable }
    }

    override func makeScanClosure() -> ScanClosure {
        let mode = self.mode
        let volume = externalVolume?.url
        let root = largeFileRoot
        let threshold = max(1, minimumSizeMB) * 1_000_000
        let lfOptions = DiskCleanupScanner.LargeFileOptions(
            includeLibrary: largeFileIncludeLibrary,
            fileType: largeFileType,
            ageFilter: largeFileAge,
            sort: largeFileSort
        )
        return { ignore, progress, cancelled in
            switch mode {
            case .cleanup:
                return DiskCleanupScanner.scan(options: DiskCleanupScanner.Options(), ignoreList: ignore, progress: progress, cancelled: cancelled)
            case .external:
                guard let volume else { return ScanReport.empty() }
                return DiskCleanupScanner.scan(options: DiskCleanupScanner.Options(includeTrash: true, externalVolume: volume), ignoreList: ignore, progress: progress, cancelled: cancelled)
            case .largeFiles:
                guard let root else { return ScanReport.empty() }
                return DiskCleanupScanner.scanLargeFiles(root: root, minimumSize: threshold, ignoreList: ignore, options: lfOptions, progress: progress, cancelled: cancelled)
            case .spaceMap:
                return ScanReport.empty()
            }
        }
    }

    override func runScan() async {
        if mode == .spaceMap {
            await runSpaceMapScan()
            return
        }
        if mode == .external, let volume = externalVolume {
            extraRoots = [volume.url]
        } else if mode == .largeFiles, let root = largeFileRoot {
            extraRoots = [root]
        } else {
            extraRoots = []
        }
        await super.runScan()
    }

    func startSpaceMapScan(root: URL? = nil) {
        if let root { spaceMapRoot = root }
        mode = .spaceMap
        extraRoots = [spaceMapRoot]
        startScan()
    }

    private func runSpaceMapScan() async {
        cancelFlag.cancel()
        let flag = CancelFlag()
        cancelFlag = flag
        isScanning = true
        progress = 0.04
        phase = L("Mapping %@…", spaceMapRoot.lastPathComponent)
        let root = spaceMapRoot
        let ignore = ignoreList.paths
        let relay = ScanProgressRelay { update in
            Task { @MainActor in
                guard !flag.isCancelled else { return }
                self.progress = max(0.02, min(0.99, update.fraction))
                self.phase = update.message
            }
        }
        let output = await Task.detached(priority: .userInitiated) {
            DiskMapScanner.scan(root: root, ignoreList: ignore, progress: { relay.send($0) }, cancelled: { flag.isCancelled })
        }.value
        guard flag === cancelFlag else { return }
        guard !flag.isCancelled else {
            isScanning = false
            phase = L("Scan cancelled")
            progress = 0
            toast(L("Scan cancelled"))
            return
        }
        spaceMapNode = output?.root
        spaceMapTruncated = output?.truncated ?? false
        spaceMapSkipped = output?.skipped ?? []
        isScanning = false
        progress = 1
        phase = L("Map ready")
    }

    func requestTrashMapNode(_ node: DiskMapNode) {
        guard !node.isProtected, !node.isSyntheticGroup else {
            toast(L("This location is protected"))
            return
        }
        guard let fp = FileSafety.fingerprint(of: node.url) else {
            toast(L("Already gone"))
            return
        }
        let item = ScanItem.make(
            url: node.url,
            category: .largeFile,
            size: node.size,
            fingerprint: fp,
            location: PathDisplay.short(node.url.deletingLastPathComponent().path),
            detail: L("Selected from Disk Space Map"),
            scope: .diskCleanup
        )
        extraRoots = [spaceMapRoot]
        presentTrashConfirmation(items: [item], title: L("Move %@ to the Trash?", node.name))
    }

    func requestMoveToExternal(destinationFolder: URL) {
        let chosen = selectedItems()
        guard !chosen.isEmpty else {
            toast(L("Select at least one item first."))
            return
        }
        let bytes = chosen.reduce(0) { $0 + $1.size }
        confirmation = ConfirmationRequest(
            title: chosen.count == 1
                ? L("Move 1 item to %@?", destinationFolder.lastPathComponent)
                : L("Move %d items to %@?", chosen.count, destinationFolder.lastPathComponent),
            message: L("Purr copies each selected file to %@, verifies its size, and then moves the original to the Trash so nothing is lost.", PathDisplay.short(destinationFolder.path)),
            actionLabelKey: "Move to Drive",
            isPermanent: false,
            itemCount: chosen.count,
            byteCount: bytes,
            items: chosen,
            action: .moveToExternal(destinationFolder)
        )
    }

    func startExternalScan(_ volume: VolumeInfo) {
        mode = .external
        externalVolume = volume
        report = nil
        selectedIDs = []
        startScan()
    }

    func startLargeFileScan(root: URL, minimumMB: Int64) {
        mode = .largeFiles
        largeFileRoot = root
        minimumSizeMB = minimumMB
        extraRoots = [root]
        report = nil
        selectedIDs = []
        startScan()
    }

    func switchToCleanup() {
        mode = .cleanup
        externalVolume = nil
        largeFileRoot = nil
        extraRoots = []
        report = nil
        selectedIDs = []
        startScan()
    }

    func refreshDrives() {
        driveChoices = FileSafety.volumes().filter { $0.isExternal || $0.isRemovable }
    }

    override func requestRemoveSelected(title: String? = nil, message: String? = nil, label: String? = nil) {
        if mode == .external {
            let chosen = selectedItems()
            guard !chosen.isEmpty else {
                toast(L("Select at least one item first."))
                return
            }
            guard chosen.allSatisfy({ $0.isExternal }) else {
                toast(L("Outside approved folders"))
                return
            }
            let totalBytes = chosen.reduce(0) { $0 + $1.size }
            let confirmTitle = chosen.count == 1
                ? L("Permanently erase 1 item (%@)?", Fmt.bytes(totalBytes))
                : L("Permanently erase %d items (%@)?", chosen.count, Fmt.bytes(totalBytes))
            confirmation = ConfirmationRequest(
                title: confirmTitle,
                message: L("These paths will be erased immediately. There is no Trash and no undo."),
                actionLabelKey: "Delete Permanently",
                isPermanent: true,
                itemCount: chosen.count,
                byteCount: totalBytes,
                items: chosen,
                action: .deleteExternalTrash
            )
            return
        }
        super.requestRemoveSelected(title: title, message: message, label: label)
    }

    override func performConfirmed(_ request: ConfirmationRequest) {
        guard !isWorking else { return }
        if case .moveToExternal(let destination) = request.action {
            confirmation = nil
            isWorking = true
            let ignore = ignoreList.paths
            let roots = extraRoots
            let items = request.items
            Task {
                let outcome = await Task.detached(priority: .userInitiated) {
                    FileSafety.moveToExternalFolder(items, destinationFolder: destination, extraRoots: roots, ignoreList: ignore)
                }.value
                self.isWorking = false
                self.apply(outcome, actionKey: "Move to Drive", movedToTrash: true)
            }
            return
        }
        if case .deleteExternalTrash = request.action {
            confirmation = nil
            let items = request.items.filter { $0.isExternal }
            guard !items.isEmpty else { return }
            isWorking = true
            let ignore = ignoreList.paths
            Task {
                let outcome = await Task.detached(priority: .userInitiated) {
                    FileSafety.permanentlyDelete(items, ignoreList: ignore)
                }.value
                self.isWorking = false
                self.apply(outcome, actionKey: "Permanent Delete", movedToTrash: false)
            }
            return
        }
        if case .emptyTrash = request.action {
            confirmation = nil
            isWorking = true
            let ignore = ignoreList.paths
            let reviewed = request.items
            Task {
                let outcome = await Task.detached(priority: .userInitiated) {
                    FileSafety.emptyTrash(reviewed, ignoreList: ignore)
                }.value
                self.isWorking = false
                self.apply(outcome, actionKey: "Empty Trash", movedToTrash: false)
            }
            return
        }
        super.performConfirmed(request)
    }

    override func apply(_ outcome: OperationOutcome, actionKey: String, movedToTrash: Bool = true) {
        super.apply(outcome, actionKey: actionKey, movedToTrash: movedToTrash)
        if mode == .spaceMap {
            for result in outcome.results where result.success {
                spaceMapNode = spaceMapNode?.removing(path: result.path)
            }
        }
    }

    func requestEmptyTrash() {
        let trash = trashItems.filter { !$0.isExternal }
        guard !trash.isEmpty else {
            toast(L("The Trash is already empty."))
            return
        }
        let confirmTitle = trash.count == 1
            ? L("Empty 1 Trash item permanently?")
            : L("Empty %d Trash items permanently?", trash.count)
        confirmation = ConfirmationRequest(
            title: confirmTitle,
            message: L("This permanently erases the contents of your Trash. It cannot be undone."),
            actionLabelKey: "Empty Trash",
            isPermanent: true,
            itemCount: trash.count,
            byteCount: trash.reduce(0) { $0 + $1.size },
            items: trash,
            action: .emptyTrash
        )
    }

    var removableEstimate: Int64 {
        items.filter { ($0.category != .trash || $0.isExternal) && !$0.isInformational && !$0.isProtected }.reduce(0) { $0 + $1.size }
    }
}

// MARK: - Maintenance

final class MaintenanceModel: BaseScanModel {
    @Published var deepScan = false

    override init(module: ModuleID = .maintenance, settings: AppSettings, ignoreList: IgnoreListStore, history: HistoryStore) {
        super.init(module: module, settings: settings, ignoreList: ignoreList, history: history)
        defaultActionScope = .maintenance
    }

    func setDeepScan(_ enabled: Bool) {
        guard deepScan != enabled else { return }
        deepScan = enabled
        selectedIDs = []
        if report != nil {
            startScan()
        }
    }

    override func makeScanClosure() -> ScanClosure {
        let apps = settings.extraAppFolders
        let deep = deepScan
        return { ignore, progress, cancelled in
            MaintenanceScanner.scan(
                options: MaintenanceScanner.Options(
                    deepScan: deep,
                    extraAppRoots: apps.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
                ),
                ignoreList: ignore,
                progress: progress,
                cancelled: cancelled
            )
        }
    }

    override func didFinishScan(_ report: ScanReport) async {
        guard settings.autoCleanBrokenStartupAgents else { return }
        let flag = cancelFlag
        discardVanishedInvalidAgents()
        let ignore = ignoreList.paths
        let candidates = StartupAgentAutoCleanup.candidates(from: self.report?.items ?? report.items, ignoreList: ignore)
        guard !candidates.isEmpty else { return }
        let outcome = await Task.detached(priority: .userInitiated) {
            StartupAgentAutoCleanup.clean(
                candidates,
                ignoreList: ignore,
                shouldContinue: { !flag.isCancelled }
            )
        }.value
        // A newer scan owns the report now. If this report is still current,
        // apply whatever was already moved, even if the user cancelled the
        // remainder of the cleanup.
        guard self.report?.scannedAt == report.scannedAt else { return }
        applyAutomaticStartupCleanup(outcome, candidates: candidates)
    }

    /// Optimize and Maintenance run together in a global scan. Drop findings
    /// whose file the other module already moved while this scan was finishing.
    private func discardVanishedInvalidAgents() {
        guard var current = report else { return }
        let vanishedIDs = Set(current.items.filter { item in
            item.category == .invalidLaunchAgent && item.scope == .maintenance
                && !FileSafety.existsIncludingSymlink(item.url)
        }.map(\.id))
        guard !vanishedIDs.isEmpty else { return }
        current.items.removeAll { vanishedIDs.contains($0.id) }
        report = current
        selectedIDs.subtract(vanishedIDs)
    }

    /// Removes auto-cleaned broken agents from the report after the narrow
    /// policy in `StartupAgentAutoCleanup` has moved them to the Trash.
    private func applyAutomaticStartupCleanup(_ outcome: OperationOutcome, candidates: [ScanItem]) {
        guard var current = report else { return }
        // A concurrent Optimize scan may have moved a candidate first. Treat
        // anything no longer on disk as handled, without claiming its move.
        let gonePaths = Set(candidates.filter { !FileSafety.existsIncludingSymlink($0.url) }.map(\.path))
        guard !gonePaths.isEmpty else {
            if outcome.failureCount > 0 {
                toast(L("Some broken startup agents could not be moved to the Trash."))
            }
            return
        }
        let removedIDs = Set(current.items.filter { gonePaths.contains($0.path) }.map(\.id))
        current.items.removeAll { gonePaths.contains($0.path) }

        let moved = outcome.results.filter { $0.success && gonePaths.contains($0.path) }
        guard !moved.isEmpty else {
            report = current
            selectedIDs.subtract(removedIDs)
            let remainingFailure = outcome.results.contains { result in
                !result.success && !result.skipped && FileSafety.existsIncludingSymlink(URL(fileURLWithPath: result.path))
            }
            if remainingFailure {
                toast(L("Some broken startup agents could not be moved to the Trash."))
            }
            return
        }

        let message = moved.count == 1
            ? L("1 broken startup agent was moved to the Trash automatically.")
            : L("%d broken startup agents were moved to the Trash automatically.", moved.count)
        let movedBytes = moved.reduce(Int64(0)) { $0 + $1.bytes }
        let movedOutcome = OperationOutcome(
            title: L("Automatic startup cleanup"),
            message: message,
            results: moved,
            bytes: movedBytes
        )
        current.notes.append(message)
        report = current
        selectedIDs.subtract(removedIDs)
        history.record(
            module: module,
            actionKey: "Automatic startup cleanup",
            outcome: movedOutcome,
            detail: Fmt.items(moved.count),
            movedToTrash: true
        )
        toast(moved.count == 1
            ? L("Moved 1 broken startup agent to the Trash.")
            : L("Moved %d broken startup agents to the Trash.", moved.count))

        let remainingFailure = outcome.results.contains { result in
            !result.success && !result.skipped && FileSafety.existsIncludingSymlink(URL(fileURLWithPath: result.path))
        }
        if remainingFailure {
            toast(L("Some broken startup agents could not be moved to the Trash."))
        }
    }

    func repairSelected() {
        let chosen = selectedItems()
        guard !chosen.isEmpty else {
            toast(L("Nothing selected. Tick the findings you want to repair."))
            return
        }
        let includesDeep = chosen.contains { $0.isDeepScanCandidate }
        let message = includesDeep
            ? L("Selected items, including Deep scan candidates, will be moved to the Trash so you can put them back if an app still needs them.")
            : L("Repaired items are moved to the Trash, so you can put them back. System and live app data are never included.")
        presentTrashConfirmation(
            items: chosen,
            title: chosen.count == 1 ? L("Repair 1 finding?") : L("Repair %d findings?", chosen.count),
            message: message,
            label: "Repair"
        )
    }

    var findingCount: Int { items.filter { !$0.isInformational && !$0.isDeepScanCandidate }.count }
    var brokenPreferences: [ScanItem] { items.filter { $0.category == .brokenPreference && !$0.isInformational } }
    var brokenAliases: [ScanItem] { items.filter { $0.category == .brokenAlias && !$0.isInformational } }
    var invalidAgents: [ScanItem] { items.filter { $0.category == .invalidLaunchAgent && !$0.isInformational } }
    var leftovers: [ScanItem] { items.filter { $0.category == .leftover && !$0.isInformational && !$0.isDeepScanCandidate } }
    var deepCandidates: [ScanItem] { items.filter { $0.isDeepScanCandidate && !$0.isInformational } }
    var uncertain: [ScanItem] { items.filter { $0.isInformational } }
}

final class ScanProgressRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable (ScanProgress) -> Void)?

    init(_ handler: @escaping @Sendable (ScanProgress) -> Void) {
        self.handler = handler
    }

    func send(_ progress: ScanProgress) {
        lock.lock()
        let handler = self.handler
        lock.unlock()
        handler?(progress)
    }
}

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    var text: String
}
