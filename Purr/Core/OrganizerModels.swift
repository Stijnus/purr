import Foundation
import SwiftUI

// MARK: - Organizer file classification & strategies

enum OrganizerFileKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case screenshot
    case installer
    case archive
    case document
    case image
    case media
    case code
    case design
    case other

    var id: String { rawValue }

    var folderName: String {
        switch self {
        case .screenshot: return "Screenshots"
        case .installer: return "Installers"
        case .archive: return "Archives"
        case .document: return "Documents"
        case .image: return "Images"
        case .media: return "Audio & Video"
        case .code: return "Code & Data"
        case .design: return "Fonts & Design"
        case .other: return "Other"
        }
    }

    var title: String {
        switch self {
        case .screenshot: return L("Screenshots")
        case .installer: return L("Installers")
        case .archive: return L("Archives")
        case .document: return L("Documents")
        case .image: return L("Images")
        case .media: return L("Audio & Video")
        case .code: return L("Code & Data")
        case .design: return L("Fonts & Design")
        case .other: return L("Other")
        }
    }

    var symbol: String {
        switch self {
        case .screenshot: return "camera.viewfinder"
        case .installer: return "shippingbox.fill"
        case .archive: return "doc.zipper"
        case .document: return "doc.text.fill"
        case .image: return "photo.fill"
        case .media: return "film.fill"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .design: return "paintbrush.pointed.fill"
        case .other: return "doc.fill"
        }
    }
}

enum OfflineOrganizeStrategy: String, CaseIterable, Identifiable, Codable, Sendable {
    case tidyDownloads
    case byType
    case byDate
    case duplicatesOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tidyDownloads: return L("Smart Tidy")
        case .byType: return L("By File Type")
        case .byDate: return L("By Date (Year / Month)")
        case .duplicatesOnly: return L("Exact Duplicates")
        }
    }

    var subtitle: String {
        switch self {
        case .tidyDownloads:
            return L("Groups screenshots, installers, archives, documents, media and duplicates into tidy folders.")
        case .byType:
            return L("Sorts every recognized file into a category folder, optionally split by year and month.")
        case .byDate:
            return L("Organizes files into YYYY / YYYY-MM folders using their modification date.")
        case .duplicatesOnly:
            return L("Finds byte-identical copies (SHA-256) and moves redundant duplicates into a Duplicates folder.")
        }
    }

    var symbol: String {
        switch self {
        case .tidyDownloads: return "tray.full.fill"
        case .byType: return "folder.fill.badge.gearshape"
        case .byDate: return "calendar"
        case .duplicatesOnly: return "doc.on.doc.fill"
        }
    }
}

struct OfflineRuleOptions: Equatable, Codable, Sendable {
    var strategy: OfflineOrganizeStrategy = .tidyDownloads
    var groupByYearMonth: Bool = false
    var isolateDuplicates: Bool = true
    var leaveRecentToday: Bool = false
    var leaveUnknownInPlace: Bool = true
    var includeSubfolders: Bool = false
}

// MARK: - Scanned items & planned operations

struct OrganizerItem: Identifiable, Hashable, Codable, Sendable {
    var id: Int
    var url: URL
    var relativePath: String
    var name: String
    var fileExtension: String
    var size: Int64
    var modifiedAt: Date?
    var createdAt: Date?
    var kind: OrganizerFileKind
    var fingerprint: FileFingerprint
    var contentHash: String? = nil

    var displayPath: String { PathDisplay.short(url.path) }
}

struct OrganizerScanSnapshot: Sendable {
    var rootURL: URL
    var scannedAt: Date
    var includeSubfolders: Bool
    var items: [OrganizerItem]
    var existingSubfolders: [String]
    var skipped: [SkippedItem]
    var duplicateGroupCount: Int
    var truncated: Bool
    var duration: TimeInterval

    var totalBytes: Int64 { items.reduce(0) { $0 + $1.size } }
    var displayRoot: String { PathDisplay.short(rootURL.path) }
}

enum OrganizerPlanSource: String, Codable, Hashable, Sendable {
    case offlineRule
    case duplicate
    case aiHigh
    case aiMedium
    case aiLow

    var label: String {
        switch self {
        case .offlineRule: return L("Rule")
        case .duplicate: return L("Duplicate")
        case .aiHigh: return L("AI · High")
        case .aiMedium: return L("AI · Medium")
        case .aiLow: return L("AI · Review")
        }
    }

    var isAI: Bool {
        self == .aiHigh || self == .aiMedium || self == .aiLow
    }
}

struct OrganizerOperation: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var itemID: Int
    var sourceURL: URL
    var sourceRelativePath: String
    var destinationURL: URL
    var destinationRelativePath: String
    var targetFolderRelative: String
    var originalName: String
    var targetName: String
    var size: Int64
    var kind: OrganizerFileKind
    var fingerprint: FileFingerprint
    var reason: String
    var sourceBadge: OrganizerPlanSource

    var isRename: Bool { originalName != targetName }
    var targetFolderDisplay: String {
        targetFolderRelative.isEmpty ? L("Root folder") : targetFolderRelative
    }
}

struct OrganizerPlan: Sendable {
    var rootURL: URL
    var generatedAt: Date
    var sourceLabel: String
    var isAIGenerated: Bool
    var summary: String
    var operations: [OrganizerOperation]
    var unchangedCount: Int
    var rejectedAICount: Int = 0
    var rejectedAIReasons: [String] = []
    var newFolders: [String] = []
    var promptTokens: Int? = nil
    var completionTokens: Int? = nil

    var totalBytes: Int64 { operations.reduce(0) { $0 + $1.size } }
}

struct OrganizerTargetGroup: Identifiable {
    var id: String { folderRelative }
    var folderRelative: String
    var title: String
    var isNewFolder: Bool
    var operations: [OrganizerOperation]

    var totalBytes: Int64 { operations.reduce(0) { $0 + $1.size } }
}

struct OrganizerAIPayloadPreview: Identifiable, Sendable {
    var id = UUID()
    var configuration: AIConfiguration
    var rootDisplayName: String
    var itemCount: Int
    var omittedItemCount: Int
    var allowRenames: Bool
    var manifestJSON: String
    var estimatedBytes: Int
}

// MARK: - Reversible Undo journal

struct OrganizerCompletedMove: Codable, Hashable, Sendable {
    var originalRelativePath: String
    var destinationRelativePath: String
    var size: Int64
    var movedFingerprint: FileFingerprint
}

struct OrganizerBatch: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var appliedAt: Date
    var rootPath: String
    var sourceLabel: String
    var moves: [OrganizerCompletedMove]
    var createdDirectories: [String]
    var undoneAt: Date?
    var undoSummary: String?

    var canUndo: Bool { undoneAt == nil && !moves.isEmpty }
    var totalBytes: Int64 { moves.reduce(0) { $0 + $1.size } }
    var rootURL: URL { URL(fileURLWithPath: rootPath, isDirectory: true) }
    var displayRoot: String { PathDisplay.short(rootPath) }
}

@MainActor
final class OrganizerUndoStore: ObservableObject {
    @Published private(set) var batches: [OrganizerBatch] = []
    private let fileURL: URL
    private let limit = 50

    init(fileURL: URL = AppPaths.organizerHistoryFile) {
        self.fileURL = fileURL
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([OrganizerBatch].self, from: data) else {
            batches = []
            return
        }
        batches = decoded.sorted { $0.appliedAt > $1.appliedAt }
    }

    func record(_ batch: OrganizerBatch) {
        batches.insert(batch, at: 0)
        if batches.count > limit {
            batches = Array(batches.prefix(limit))
        }
        save()
    }

    func markUndone(batchID: UUID, at date: Date = Date(), summary: String) {
        guard let index = batches.firstIndex(where: { $0.id == batchID }) else { return }
        batches[index].undoneAt = date
        batches[index].undoSummary = summary
        save()
    }

    func clear() {
        batches = []
        save()
    }

    private func save() {
        try? AppPaths.ensureSupportDirectory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(batches) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

// MARK: - Organizer ViewModel

@MainActor
final class OrganizerModel: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case offline
        case ai
        case history

        var id: String { rawValue }
        var title: String {
            switch self {
            case .offline: return L("Offline Rules")
            case .ai: return L("AI Structure")
            case .history: return L("Undo History")
            }
        }
        var symbol: String {
            switch self {
            case .offline: return "slider.horizontal.3"
            case .ai: return "sparkles"
            case .history: return "arrow.uturn.backward.circle"
            }
        }
    }

    let settings: AppSettings
    let ignoreList: IgnoreListStore
    let history: HistoryStore
    let undoStore: OrganizerUndoStore

    @Published var mode: Mode = .offline
    @Published var selectedRoot: URL?
    @Published var rootRefusalMessage: String?
    @Published var ruleOptions = OfflineRuleOptions()
    @Published var snapshot: OrganizerScanSnapshot?
    @Published var plan: OrganizerPlan?
    @Published var selectedOperationIDs: Set<String> = []
    @Published var isScanning = false
    @Published var isPlanningAI = false
    @Published var isWorking = false
    @Published var progress: Double = 0
    @Published var phase: String = ""
    @Published var aiErrorMessage: String?
    @Published var aiGoalOverride: String = ""
    @Published var pendingAIPayload: OrganizerAIPayloadPreview?
    @Published var pendingApplyConfirmation: ConfirmationRequest?
    @Published var pendingUndoBatch: OrganizerBatch?
    @Published var outcome: OperationOutcome?
    @Published var toast: String?
    @Published var showSkipped = false

    private var scanTask: Task<Void, Never>?
    private var aiTask: Task<Void, Never>?
    private var cancelFlag = CancelFlag()
    private var toastTask: Task<Void, Never>?

    init(
        settings: AppSettings,
        ignoreList: IgnoreListStore,
        history: HistoryStore,
        undoStore: OrganizerUndoStore? = nil
    ) {
        self.settings = settings
        self.ignoreList = ignoreList
        self.history = history
        self.undoStore = undoStore ?? OrganizerUndoStore()
    }

    var undoableBatchesCount: Int {
        undoStore.batches.filter(\.canUndo).count
    }

    var latestUndoableBatch: OrganizerBatch? {
        undoStore.batches.first(where: \.canUndo)
    }

    var isBusy: Bool {
        isScanning || isPlanningAI || isWorking
    }

    func chooseRoot(_ url: URL) {
        let standardized = url.standardizedFileURL
        if let reason = OrganizerSafety.validateRoot(standardized, ignoreList: ignoreList.paths) {
            rootRefusalMessage = reason
            toast(reason)
            return
        }
        rootRefusalMessage = nil
        selectedRoot = standardized
        plan = nil
        selectedOperationIDs = []
        aiErrorMessage = nil
        startScan()
    }

    func startScan() {
        guard let root = selectedRoot else { return }
        if let reason = OrganizerSafety.validateRoot(root, ignoreList: ignoreList.paths) {
            rootRefusalMessage = reason
            toast(reason)
            return
        }
        rootRefusalMessage = nil
        cancelAIPlan()
        scanTask?.cancel()
        cancelFlag.cancel()
        let flag = CancelFlag()
        cancelFlag = flag
        isScanning = true
        progress = 0.04
        phase = L("Scanning %@…", root.lastPathComponent)
        aiErrorMessage = nil

        let includeSubfolders = ruleOptions.includeSubfolders
        let ignore = ignoreList.paths

        scanTask = Task {
            let result = await Task.detached(priority: .userInitiated) {
                OrganizerScanner.scan(
                    root: root,
                    includeSubfolders: includeSubfolders,
                    ignoreList: ignore,
                    progress: { update in
                        Task { @MainActor in
                            guard !flag.isCancelled else { return }
                            self.progress = max(0.04, min(0.98, update.fraction))
                            self.phase = update.message
                        }
                    },
                    cancelled: { flag.isCancelled }
                )
            }.value

            guard flag === self.cancelFlag else { return }
            guard !flag.isCancelled, let scanned = result else {
                self.isScanning = false
                self.progress = 0
                self.phase = L("Scan cancelled")
                return
            }

            self.snapshot = scanned
            self.isScanning = false
            self.progress = 1
            self.phase = L("Scan complete")
            if self.mode == .offline {
                self.regenerateOfflinePlan()
            } else {
                // Keep AI mode clean until the user explicitly requests a new AI plan.
                self.plan = nil
                self.selectedOperationIDs = []
            }
        }
    }

    func cancel() {
        if isScanning {
            cancelFlag.cancel()
            scanTask?.cancel()
            isScanning = false
            progress = 0
            phase = L("Scan cancelled")
            toast(L("Scan cancelled"))
        }
        if isPlanningAI {
            cancelAIPlan()
            toast(L("AI request cancelled."))
        }
    }

    func regenerateOfflinePlan() {
        guard let snapshot else {
            plan = nil
            selectedOperationIDs = []
            return
        }
        let generated = OrganizerOfflinePlanner.buildPlan(from: snapshot, options: ruleOptions)
        plan = generated
        selectedOperationIDs = Set(generated.operations.map(\.id))
        aiErrorMessage = nil
    }

    func requestAIPlan() {
        guard let snapshot else {
            toast(L("Choose and scan a folder first."))
            return
        }
        guard !snapshot.items.isEmpty else {
            toast(L("There are no eligible files to organize in this folder."))
            return
        }
        guard settings.aiOrganizerEnabled else {
            aiErrorMessage = AIClientError.disabled.localizedDescription
            toast(AIClientError.disabled.localizedDescription)
            return
        }
        let config = activeAIConfiguration()
        do {
            try AIClient.validate(config)
        } catch {
            aiErrorMessage = error.localizedDescription
            toast(error.localizedDescription)
            return
        }
        aiErrorMessage = nil
        let preview = OrganizerAIPlanner.buildPayloadPreview(
            snapshot: snapshot,
            configuration: config,
            allowRenames: settings.aiAllowRenames
        )
        // Cloud endpoints always require an explicit payload confirmation sheet before
        // sending even filename metadata off this Mac.
        if !config.isLocalEndpoint {
            pendingAIPayload = preview
        } else {
            executeAIPlan(preview: preview)
        }
    }

    func inspectAIPayload() {
        guard let snapshot else {
            toast(L("Choose and scan a folder first."))
            return
        }
        let config = activeAIConfiguration()
        pendingAIPayload = OrganizerAIPlanner.buildPayloadPreview(
            snapshot: snapshot,
            configuration: config,
            allowRenames: settings.aiAllowRenames
        )
    }

    func executeAIPlan(preview: OrganizerAIPayloadPreview, session: URLSession? = nil) {
        guard let snapshot else { return }
        pendingAIPayload = nil
        aiTask?.cancel()
        isPlanningAI = true
        aiErrorMessage = nil
        phase = preview.configuration.isLocalEndpoint
            ? L("Asking local model %@…", preview.configuration.trimmedModel)
            : L("Requesting structure plan from %@…", preview.configuration.endpointHost)

        let allowRenames = preview.allowRenames
        let config = preview.configuration
        let ignore = ignoreList.paths

        aiTask = Task {
            do {
                let generated = try await OrganizerAIPlanner.generatePlan(
                    snapshot: snapshot,
                    configuration: config,
                    allowRenames: allowRenames,
                    ignoreList: ignore,
                    session: session
                )
                guard !Task.isCancelled else { return }
                self.plan = generated
                self.selectedOperationIDs = Set(generated.operations.map(\.id))
                self.isPlanningAI = false
                self.phase = L("AI plan ready")
                if generated.operations.isEmpty {
                    self.toast(L("No moves proposed — folder already looks tidy."))
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.isPlanningAI = false
                self.phase = ""
                self.aiErrorMessage = error.localizedDescription
                self.toast(error.localizedDescription)
            }
        }
    }

    func cancelAIPlan() {
        aiTask?.cancel()
        aiTask = nil
        isPlanningAI = false
    }

    private func activeAIConfiguration() -> AIConfiguration {
        var config = settings.aiConfiguration
        let overrideGoal = aiGoalOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        if !overrideGoal.isEmpty {
            if config.customInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                config.customInstructions = overrideGoal
            } else {
                config.customInstructions += "\n" + overrideGoal
            }
        }
        return config
    }

    // MARK: Selection & filtering

    func filteredOperations(query: String) -> [OrganizerOperation] {
        guard let ops = plan?.operations else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ops }
        return ops.filter { op in
            op.originalName.localizedCaseInsensitiveContains(trimmed)
                || op.targetName.localizedCaseInsensitiveContains(trimmed)
                || op.sourceRelativePath.localizedCaseInsensitiveContains(trimmed)
                || op.destinationRelativePath.localizedCaseInsensitiveContains(trimmed)
                || op.targetFolderRelative.localizedCaseInsensitiveContains(trimmed)
                || op.reason.localizedCaseInsensitiveContains(trimmed)
        }
    }

    func groupedOperations(query: String) -> [OrganizerTargetGroup] {
        let filtered = filteredOperations(query: query)
        let newSet = Set(plan?.newFolders ?? [])
        let grouped = Dictionary(grouping: filtered) { $0.targetFolderRelative }
        return grouped.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.map { key in
            let ops = (grouped[key] ?? []).sorted {
                $0.originalName.localizedCaseInsensitiveCompare($1.originalName) == .orderedAscending
            }
            return OrganizerTargetGroup(
                folderRelative: key,
                title: key.isEmpty ? L("Root folder") : key,
                isNewFolder: newSet.contains(key),
                operations: ops
            )
        }
    }

    var selectedOperations: [OrganizerOperation] {
        (plan?.operations ?? []).filter { selectedOperationIDs.contains($0.id) }
    }

    func toggle(_ op: OrganizerOperation) {
        if selectedOperationIDs.contains(op.id) {
            selectedOperationIDs.remove(op.id)
        } else {
            selectedOperationIDs.insert(op.id)
        }
    }

    func toggleGroup(_ group: OrganizerTargetGroup) {
        let ids = Set(group.operations.map(\.id))
        if ids.isSubset(of: selectedOperationIDs) {
            selectedOperationIDs.subtract(ids)
        } else {
            selectedOperationIDs.formUnion(ids)
        }
    }

    func selectAll(query: String) {
        selectedOperationIDs.formUnion(filteredOperations(query: query).map(\.id))
    }

    func deselectVisible(query: String) {
        selectedOperationIDs.subtract(filteredOperations(query: query).map(\.id))
    }

    func deselectAll() {
        selectedOperationIDs = []
    }

    // MARK: Apply & Undo

    func requestApplySelected() {
        guard let plan else { return }
        let chosen = selectedOperations
        guard !chosen.isEmpty else {
            toast(L("Select at least one move first."))
            return
        }
        let scanItems = chosen.map { op in
            ScanItem(
                id: op.id,
                url: op.sourceURL,
                name: "\(op.sourceRelativePath) → \(op.destinationRelativePath)",
                category: .largeFile,
                size: op.size,
                fingerprint: op.fingerprint,
                location: op.targetFolderDisplay,
                detail: op.reason,
                scope: .none
            )
        }
        let newFolderCount = Set(chosen.map(\.targetFolderRelative)).intersection(Set(plan.newFolders)).count
        let title = chosen.count == 1
            ? L("Move 1 file?")
            : L("Move %d files?", chosen.count)
        let folderNote = newFolderCount > 0
            ? (newFolderCount == 1
               ? L(" 1 new subfolder will be created inside %@.", PathDisplay.short(plan.rootURL.path))
               : L(" %d new subfolders will be created inside %@.", newFolderCount, PathDisplay.short(plan.rootURL.path)))
            : ""
        let message = L("No files are deleted or overwritten. Every move is recorded locally so you can undo this batch in one click.") + folderNote

        pendingApplyConfirmation = ConfirmationRequest(
            title: title,
            message: message,
            actionLabelKey: "Apply Moves",
            isPermanent: false,
            itemCount: chosen.count,
            byteCount: chosen.reduce(0) { $0 + $1.size },
            items: scanItems,
            action: .custom(title: title, message: message, label: "Apply Moves", isPermanent: false)
        )
    }

    func performConfirmedApply() {
        guard !isWorking, let plan else { return }
        let chosen = selectedOperations
        pendingApplyConfirmation = nil
        guard !chosen.isEmpty else { return }
        isWorking = true

        let root = plan.rootURL
        let label = plan.sourceLabel
        let ignore = ignoreList.paths

        Task {
            let result = await Task.detached(priority: .userInitiated) {
                OrganizerExecutor.apply(
                    operations: chosen,
                    rootURL: root,
                    sourceLabel: label,
                    ignoreList: ignore
                )
            }.value

            self.isWorking = false
            self.outcome = result.outcome
            if let batch = result.batch {
                self.undoStore.record(batch)
            }
            self.history.record(
                module: .organizer,
                actionKey: plan.isAIGenerated ? "AI Organize" : "Organize Folder",
                outcome: result.outcome,
                detail: PathDisplay.short(root.path),
                movedToTrash: false
            )
            if result.outcome.successCount > 0 {
                SoundPlayer.playSuccess(enabled: self.settings.soundEnabled, name: self.settings.soundName)
                // Re-scan the folder so the preview reflects the updated disk state.
                self.startScan()
            } else if result.outcome.failureCount > 0 {
                self.toast(L("Some files could not be moved."))
            }
        }
    }

    func performUndo(_ batch: OrganizerBatch) {
        guard !isWorking, batch.canUndo else { return }
        pendingUndoBatch = nil
        isWorking = true
        let ignore = ignoreList.paths

        Task {
            let result = await Task.detached(priority: .userInitiated) {
                OrganizerExecutor.undo(batch: batch, ignoreList: ignore)
            }.value

            self.isWorking = false
            self.outcome = result.outcome
            if result.outcome.successCount > 0 {
                let summary = result.fullyUndone
                    ? L("All %d moves restored", result.outcome.successCount)
                    : L("Restored %d of %d moves", result.outcome.successCount, batch.moves.count)
                self.undoStore.markUndone(batchID: batch.id, summary: summary)
                SoundPlayer.playSuccess(enabled: self.settings.soundEnabled, name: self.settings.soundName)
            }
            self.history.record(
                module: .organizer,
                actionKey: "Undo Organize",
                outcome: result.outcome,
                detail: batch.displayRoot,
                movedToTrash: false
            )
            if let currentRoot = self.selectedRoot,
               FileSafety.canonicalPath(currentRoot.path).lowercased() == FileSafety.canonicalPath(batch.rootPath).lowercased() {
                self.startScan()
            }
        }
    }

    func excludeFromPlan(_ op: OrganizerOperation, addToIgnoreList: Bool = false) {
        if addToIgnoreList {
            ignoreList.add(op.sourceURL)
            toast(L("Add to Ignore List") + ": " + op.originalName)
        }
        selectedOperationIDs.remove(op.id)
        if var current = plan {
            current.operations.removeAll { $0.id == op.id }
            current.unchangedCount += 1
            plan = current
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
