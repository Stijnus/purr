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

enum OrganizerSubfolderDepth: Int, CaseIterable, Identifiable, Codable, Sendable {
    case one = 1
    case two = 2
    case three = 3
    case deep = 6

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .one: return L("1 level")
        case .two: return L("2 levels")
        case .three: return L("3 levels")
        case .deep: return L("Up to 6 levels")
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
    var subfolderDepth: OrganizerSubfolderDepth = .deep
}

struct OrganizerSubfolderSummary: Identifiable, Hashable, Codable, Sendable {
    var id: String { relativePath }
    var relativePath: String
    var depth: Int
    var directFileCount: Int
    var totalFileCount: Int
    var totalBytes: Int64
    var subfolderCount: Int
    var dominantKinds: [String]
}

// MARK: - Scanned items & planned operations

enum OrganizerDuplicateKind: String, Codable, Hashable, Sendable {
    case exact
    case repeatedDownload

    var badgeTitle: String {
        switch self {
        case .exact: return L("Exact duplicate")
        case .repeatedDownload: return L("Repeated download")
        }
    }
}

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
    var duplicateKind: OrganizerDuplicateKind? = nil
    var duplicateOfItemID: Int? = nil
    var duplicateGroupSize: Int = 1
    var duplicateBaseName: String? = nil

    var displayPath: String { PathDisplay.short(url.path) }
}

struct OrganizerScanSnapshot: Sendable {
    var rootURL: URL
    var scannedAt: Date
    var includeSubfolders: Bool
    var items: [OrganizerItem]
    var existingSubfolders: [String]
    var subfolderSummaries: [OrganizerSubfolderSummary] = []
    var maxScannedDepth: Int = 0
    var skipped: [SkippedItem]
    var duplicateGroupCount: Int
    var repeatedDownloadGroupCount: Int = 0
    var exactDuplicateItemCount: Int = 0
    var repeatedDownloadItemCount: Int = 0
    var truncated: Bool
    var duration: TimeInterval

    var totalBytes: Int64 { items.reduce(0) { $0 + $1.size } }
    var displayRoot: String { PathDisplay.short(rootURL.path) }
    var topLevelSubfolderCount: Int {
        existingSubfolders.filter { !$0.contains("/") }.count
    }
}

enum OrganizerPlanSource: String, Codable, Hashable, Sendable {
    case offlineRule
    case duplicate
    case repeatedDuplicate
    case aiHigh
    case aiMedium
    case aiLow

    var label: String {
        switch self {
        case .offlineRule: return L("Rule")
        case .duplicate: return L("Duplicate")
        case .repeatedDuplicate: return L("Repeated")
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
    var duplicateKind: OrganizerDuplicateKind? = nil
    var duplicateNote: String? = nil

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
    var elapsedSeconds: TimeInterval? = nil
    var endpointHost: String? = nil
    var excludedSensitiveCount: Int = 0
    var exactDuplicateCount: Int = 0
    var repeatedDownloadCount: Int = 0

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
    var endpointURL: String
    var rootDisplayName: String
    var snapshotScannedAt: Date
    var itemCount: Int
    var omittedItemCount: Int
    var excludedSensitiveCount: Int
    var excludedSensitiveNames: [String]
    var includedItemIDs: Set<Int>
    var allowRenames: Bool
    var excludeSensitiveFiles: Bool
    var isolateDuplicates: Bool = true
    var includeSubfolders: Bool = false
    var scannedSubfolderCount: Int = 0
    var topLevelSubfolderCount: Int = 0
    var maxScannedDepth: Int = 0
    var exactDuplicateCount: Int = 0
    var repeatedDownloadCount: Int = 0
    var manifestJSON: String
    var fullRequestJSON: String
    var estimatedBytes: Int
}

// MARK: - Live AI Run Transparency & Trace

enum OrganizerAIStage: Int, CaseIterable, Sendable {
    case preparing = 0
    case connecting = 1
    case streaming = 2
    case validating = 3
    case finished = 4

    var title: String {
        switch self {
        case .preparing: return L("Prepare JSON")
        case .connecting: return L("Connect")
        case .streaming: return L("Receive Plan")
        case .validating: return L("Safety Check")
        case .finished: return L("Ready")
        }
    }
}

struct OrganizerAILogEntry: Identifiable, Sendable {
    var id = UUID()
    var offsetSeconds: TimeInterval
    var message: String
    var isWarning: Bool = false
}

struct OrganizerAIRunTrace: Sendable {
    var startedAt: Date
    var finishedAt: Date?
    var stage: OrganizerAIStage
    var endpointURL: String
    var endpointHost: String
    var modelRequested: String
    var modelUsed: String?
    var isLocal: Bool
    var itemCount: Int
    var excludedSensitiveCount: Int
    var requestBytes: Int
    var httpStatus: Int?
    var isStreaming: Bool = false
    var receivedCharacters: Int = 0
    var reasoningCharacters: Int = 0
    var reasoningPreview: String = ""
    var detectedOperations: Int = 0
    var detectedFolders: [String] = []
    var promptTokens: Int?
    var completionTokens: Int?
    var acceptedCount: Int = 0
    var rejectedCount: Int = 0
    var unchangedCount: Int = 0
    var errorMessage: String?
    var cancelled: Bool = false
    var sentManifestJSON: String
    var sentRequestJSON: String
    var rawResponseText: String?
    var log: [OrganizerAILogEntry] = []

    var isActive: Bool {
        finishedAt == nil && errorMessage == nil && !cancelled && stage != .finished
    }

    func elapsed(at now: Date = Date()) -> TimeInterval {
        (finishedAt ?? now).timeIntervalSince(startedAt)
    }

    mutating func appendLog(_ message: String, isWarning: Bool = false, at now: Date = Date()) {
        let entry = OrganizerAILogEntry(
            offsetSeconds: max(0, now.timeIntervalSince(startedAt)),
            message: message,
            isWarning: isWarning
        )
        log.append(entry)
        if log.count > 40 {
            log.removeFirst(log.count - 40)
        }
    }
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
    @Published var offlinePlan: OrganizerPlan?
    @Published var aiPlan: OrganizerPlan?
    @Published var offlineSelectedOperationIDs: Set<String> = []
    @Published var aiSelectedOperationIDs: Set<String> = []
    @Published var isScanning = false
    @Published var isPlanningAI = false
    @Published var isWorking = false
    @Published var progress: Double = 0
    @Published var phase: String = ""
    @Published var aiErrorMessage: String?
    @Published var aiGoalOverride: String = ""
    @Published var aiExcludeSensitiveFiles: Bool = true
    @Published var aiIsolateDuplicates: Bool = true
    @Published var aiRunTrace: OrganizerAIRunTrace?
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

    /// Active plan for the current mode — keeping Offline and AI plans separate
    /// so switching tabs never discards an AI plan.
    var plan: OrganizerPlan? {
        switch mode {
        case .offline: return offlinePlan
        case .ai: return aiPlan
        case .history: return aiPlan ?? offlinePlan
        }
    }

    var selectedOperationIDs: Set<String> {
        get {
            switch mode {
            case .ai: return aiSelectedOperationIDs
            case .offline, .history: return offlineSelectedOperationIDs
            }
        }
        set {
            switch mode {
            case .ai: aiSelectedOperationIDs = newValue
            case .offline, .history: offlineSelectedOperationIDs = newValue
            }
        }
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
        offlinePlan = nil
        aiPlan = nil
        aiRunTrace = nil
        offlineSelectedOperationIDs = []
        aiSelectedOperationIDs = []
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
        let maxDepth = ruleOptions.subfolderDepth.rawValue
        let ignore = ignoreList.paths

        scanTask = Task {
            let result = await Task.detached(priority: .userInitiated) {
                OrganizerScanner.scan(
                    root: root,
                    includeSubfolders: includeSubfolders,
                    maxDepth: maxDepth,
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
            // Always refresh offline preview and clear stale AI plan after a rescan.
            self.regenerateOfflinePlan()
            self.aiPlan = nil
            self.aiSelectedOperationIDs = []
            self.aiRunTrace = nil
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

    func setIncludeSubfolders(_ include: Bool) {
        guard ruleOptions.includeSubfolders != include else { return }
        ruleOptions.includeSubfolders = include
        if selectedRoot != nil {
            startScan()
        }
    }

    func setSubfolderDepth(_ depth: OrganizerSubfolderDepth) {
        guard ruleOptions.subfolderDepth != depth else { return }
        ruleOptions.subfolderDepth = depth
        if ruleOptions.includeSubfolders && selectedRoot != nil {
            startScan()
        }
    }

    func regenerateOfflinePlan() {
        guard let snapshot else {
            offlinePlan = nil
            offlineSelectedOperationIDs = []
            return
        }
        let generated = OrganizerOfflinePlanner.buildPlan(from: snapshot, options: ruleOptions)
        offlinePlan = generated
        offlineSelectedOperationIDs = Set(generated.operations.map(\.id))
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
        let config = activeAIEndpointConfiguration()
        do {
            try AIClient.validateEndpoint(config, hasStoredKey: settings.aiHasStoredKey)
        } catch {
            aiErrorMessage = error.localizedDescription
            toast(error.localizedDescription)
            return
        }
        aiErrorMessage = nil
        let excludeSensitive = !config.isLocalEndpoint && aiExcludeSensitiveFiles
        let preview = OrganizerAIPlanner.buildPayloadPreview(
            snapshot: snapshot,
            configuration: config,
            allowRenames: settings.aiAllowRenames,
            excludeSensitiveFiles: excludeSensitive,
            isolateDuplicates: aiIsolateDuplicates
        )
        guard preview.itemCount > 0 else {
            let msg = L("All files in this folder were excluded by the sensitive-filename filter. Use Offline Rules or a local Ollama model instead.")
            aiErrorMessage = msg
            toast(msg)
            return
        }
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
        let config = activeAIEndpointConfiguration()
        let excludeSensitive = !config.isLocalEndpoint && aiExcludeSensitiveFiles
        pendingAIPayload = OrganizerAIPlanner.buildPayloadPreview(
            snapshot: snapshot,
            configuration: config,
            allowRenames: settings.aiAllowRenames,
            excludeSensitiveFiles: excludeSensitive,
            isolateDuplicates: aiIsolateDuplicates
        )
    }

    func rebuildPendingAIPayload(excludeSensitive: Bool) {
        aiExcludeSensitiveFiles = excludeSensitive
        guard let snapshot else { return }
        let config = activeAIEndpointConfiguration()
        pendingAIPayload = OrganizerAIPlanner.buildPayloadPreview(
            snapshot: snapshot,
            configuration: config,
            allowRenames: settings.aiAllowRenames,
            excludeSensitiveFiles: !config.isLocalEndpoint && excludeSensitive,
            isolateDuplicates: aiIsolateDuplicates
        )
    }

    func executeAIPlan(preview: OrganizerAIPayloadPreview, session: URLSession? = nil) {
        guard let snapshot else { return }
        guard settings.aiOrganizerEnabled else {
            aiErrorMessage = AIClientError.disabled.localizedDescription
            toast(AIClientError.disabled.localizedDescription)
            return
        }
        // Attach the Keychain key ONLY for the exact approved endpoint preset/host at transmission time
        // so UI previews never decrypt Keychain secrets and newly saved keys work immediately.
        var approvedPreview = preview
        if approvedPreview.configuration.trimmedAPIKey == nil,
           approvedPreview.configuration.isHostAllowedForPreset {
            approvedPreview.configuration.apiKey = AIKeychainStore.loadKey(
                for: approvedPreview.configuration.preset,
                host: approvedPreview.configuration.keychainHostScope
            )
        }
        do {
            try AIClient.validate(approvedPreview.configuration)
        } catch {
            aiErrorMessage = error.localizedDescription
            toast(error.localizedDescription)
            return
        }
        guard snapshot.scannedAt == approvedPreview.snapshotScannedAt else {
            pendingAIPayload = nil
            let msg = L("Folder contents changed after the payload was prepared. Review the refreshed payload before sending.")
            aiErrorMessage = msg
            toast(msg)
            return
        }
        guard approvedPreview.itemCount > 0 else {
            pendingAIPayload = nil
            let msg = L("There are no eligible files in this payload to send.")
            aiErrorMessage = msg
            toast(msg)
            return
        }

        pendingAIPayload = nil
        aiTask?.cancel()
        isPlanningAI = true
        aiErrorMessage = nil

        var initialTrace = OrganizerAIRunTrace(
            startedAt: Date(),
            finishedAt: nil,
            stage: .preparing,
            endpointURL: approvedPreview.endpointURL,
            endpointHost: approvedPreview.configuration.endpointHost,
            modelRequested: approvedPreview.configuration.trimmedModel,
            modelUsed: nil,
            isLocal: approvedPreview.configuration.isLocalEndpoint,
            itemCount: approvedPreview.itemCount,
            excludedSensitiveCount: approvedPreview.excludedSensitiveCount,
            requestBytes: approvedPreview.estimatedBytes,
            httpStatus: nil,
            sentManifestJSON: approvedPreview.manifestJSON,
            sentRequestJSON: approvedPreview.fullRequestJSON
        )
        let sensitiveNote = approvedPreview.excludedSensitiveCount > 0
            ? L(" (%d sensitive excluded)", approvedPreview.excludedSensitiveCount)
            : ""
        initialTrace.appendLog(
            L("Prepared metadata-only JSON: %d items%@, %@ — 0 bytes of file content.",
              approvedPreview.itemCount, sensitiveNote, Fmt.bytes(Int64(approvedPreview.estimatedBytes)))
        )
        aiRunTrace = initialTrace
        phase = approvedPreview.configuration.isLocalEndpoint
            ? L("Connecting to local model %@…", approvedPreview.configuration.trimmedModel)
            : L("Connecting to %@…", approvedPreview.configuration.endpointHost)

        let ignore = ignoreList.paths

        aiTask = Task { [weak self] in
            var lastLoggedOpsBucket = -1
            var loggedReasoning = false

            do {
                let (generated, completion) = try await OrganizerAIPlanner.generatePlanWithCompletion(
                    preview: approvedPreview,
                    snapshot: snapshot,
                    ignoreList: ignore,
                    session: session,
                    onProgress: { [weak self] event in
                        Task { @MainActor in
                            guard let self, self.isPlanningAI else { return }
                            switch event {
                            case .connecting(let url, let payloadBytes):
                                self.aiRunTrace?.stage = .connecting
                                self.aiRunTrace?.requestBytes = payloadBytes
                                let transport = approvedPreview.configuration.isLocalEndpoint
                                    ? L("Local loopback")
                                    : L("HTTPS TLS 1.2+, redirects blocked")
                                self.aiRunTrace?.appendLog(
                                    L("POST %@ (%@ · %@)", url, Fmt.bytes(Int64(payloadBytes)), transport)
                                )
                                self.phase = L("Sending metadata JSON to %@…", approvedPreview.configuration.endpointHost)

                            case .connected(let statusCode, let streaming):
                                self.aiRunTrace?.httpStatus = statusCode
                                self.aiRunTrace?.isStreaming = streaming
                                self.aiRunTrace?.stage = .streaming
                                self.aiRunTrace?.appendLog(
                                    streaming
                                        ? L("HTTP %d OK — streaming structure plan from %@…", statusCode, approvedPreview.configuration.trimmedModel)
                                        : L("HTTP %d OK — receiving response from %@…", statusCode, approvedPreview.configuration.trimmedModel)
                                )
                                self.phase = streaming
                                    ? L("Streaming structure plan from %@…", approvedPreview.configuration.trimmedModel)
                                    : L("Receiving response from %@…", approvedPreview.configuration.endpointHost)

                            case .reasoning(let chars, let snippet):
                                self.aiRunTrace?.stage = .streaming
                                self.aiRunTrace?.reasoningCharacters = chars
                                self.aiRunTrace?.reasoningPreview = snippet
                                if !loggedReasoning {
                                    loggedReasoning = true
                                    self.aiRunTrace?.appendLog(L("Model is reasoning before drafting the JSON plan…"))
                                }
                                self.phase = L("Model reasoning… (%d chars)", chars)

                            case .receiving(let chars, let detectedOps, let folders):
                                self.aiRunTrace?.stage = .streaming
                                self.aiRunTrace?.receivedCharacters = chars
                                self.aiRunTrace?.detectedOperations = detectedOps
                                self.aiRunTrace?.detectedFolders = folders
                                let bucket = detectedOps / 20
                                if detectedOps > 0 && bucket > lastLoggedOpsBucket {
                                    lastLoggedOpsBucket = bucket
                                    let sample = folders.prefix(3).joined(separator: ", ")
                                    self.aiRunTrace?.appendLog(
                                        sample.isEmpty
                                            ? L("Drafting moves… %d proposed so far", detectedOps)
                                            : L("Drafting moves… %d proposed so far (%@)", detectedOps, sample)
                                    )
                                }
                                if detectedOps > 0 {
                                    self.phase = L("Receiving plan… %d moves drafted", detectedOps)
                                } else {
                                    self.phase = L("Receiving plan… (%@)", Fmt.bytes(Int64(chars)))
                                }

                            case .retrying(let reason):
                                self.aiRunTrace?.appendLog(reason, isWarning: true)
                                self.phase = reason
                            }
                        }
                    }
                )
                guard !Task.isCancelled, let self else { return }

                self.aiRunTrace?.stage = .validating
                self.aiRunTrace?.appendLog(
                    L("Local safety validator verified every path: %d accepted, %d unchanged, %d blocked.",
                      generated.operations.count, generated.unchangedCount, generated.rejectedAICount),
                    isWarning: generated.rejectedAICount > 0
                )
                self.aiRunTrace?.stage = .finished
                self.aiRunTrace?.finishedAt = Date()
                self.aiRunTrace?.modelUsed = completion.modelUsed
                self.aiRunTrace?.httpStatus = completion.httpStatus
                self.aiRunTrace?.isStreaming = completion.wasStreaming
                self.aiRunTrace?.promptTokens = completion.promptTokens
                self.aiRunTrace?.completionTokens = completion.completionTokens
                self.aiRunTrace?.acceptedCount = generated.operations.count
                self.aiRunTrace?.rejectedCount = generated.rejectedAICount
                self.aiRunTrace?.unchangedCount = generated.unchangedCount
                self.aiRunTrace?.rawResponseText = completion.jsonText

                self.aiPlan = generated
                self.aiSelectedOperationIDs = Set(generated.operations.map(\.id))
                self.isPlanningAI = false
                self.phase = L("AI plan ready")
                if generated.operations.isEmpty {
                    self.toast(L("No moves proposed — folder already looks tidy."))
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.isPlanningAI = false
                self.phase = ""
                let message = error.localizedDescription
                self.aiErrorMessage = message
                self.aiRunTrace?.finishedAt = Date()
                self.aiRunTrace?.errorMessage = message
                self.aiRunTrace?.appendLog(message, isWarning: true)
                self.toast(message)
            }
        }
    }

    func cancelAIPlan() {
        let wasPlanning = isPlanningAI
        aiTask?.cancel()
        aiTask = nil
        isPlanningAI = false
        if wasPlanning {
            aiRunTrace?.cancelled = true
            aiRunTrace?.finishedAt = Date()
            aiRunTrace?.appendLog(L("Cancelled by user."), isWarning: true)
        }
    }

    private func activeAIEndpointConfiguration() -> AIConfiguration {
        var config = settings.aiEndpointConfiguration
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
        let ids = selectedOperationIDs
        return (plan?.operations ?? []).filter { ids.contains($0.id) }
    }

    func toggle(_ op: OrganizerOperation) {
        var ids = selectedOperationIDs
        if ids.contains(op.id) {
            ids.remove(op.id)
        } else {
            ids.insert(op.id)
        }
        selectedOperationIDs = ids
    }

    func toggleGroup(_ group: OrganizerTargetGroup) {
        let groupIDs = Set(group.operations.map(\.id))
        var ids = selectedOperationIDs
        if groupIDs.isSubset(of: ids) {
            ids.subtract(groupIDs)
        } else {
            ids.formUnion(groupIDs)
        }
        selectedOperationIDs = ids
    }

    func selectAll(query: String) {
        var ids = selectedOperationIDs
        ids.formUnion(filteredOperations(query: query).map(\.id))
        selectedOperationIDs = ids
    }

    func deselectVisible(query: String) {
        var ids = selectedOperationIDs
        ids.subtract(filteredOperations(query: query).map(\.id))
        selectedOperationIDs = ids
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
        let isAI = plan.isAIGenerated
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
                actionKey: isAI ? "AI Organize" : "Organize Folder",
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
        var ids = selectedOperationIDs
        ids.remove(op.id)
        selectedOperationIDs = ids

        if mode == .ai {
            if var current = aiPlan {
                current.operations.removeAll { $0.id == op.id }
                current.unchangedCount += 1
                aiPlan = current
            }
        } else if var current = offlinePlan {
            current.operations.removeAll { $0.id == op.id }
            current.unchangedCount += 1
            offlinePlan = current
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
