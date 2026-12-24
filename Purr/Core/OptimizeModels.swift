import Foundation
import SwiftUI
import AppKit

// MARK: - Diagnostic values

enum OptimizeStatus: String, Sendable, Equatable {
    case good, attention, critical, info
}

/// Where a performance check or recommendation leads. Settings macOS reserves
/// for itself open System Settings; Purr modules open in-app.
enum OptimizeRoute: String, Sendable, Equatable {
    case batterySettings
    case loginItemsSettings
    case softwareUpdate
    case accessibilityDisplay
    case activityMonitor
    case healthCPU
    case healthMemory
    case healthDisk
    case diskCleanup
    case loginItems
    case maintenance

    var isExternal: Bool {
        switch self {
        case .healthCPU, .healthMemory, .healthDisk, .diskCleanup, .loginItems, .maintenance:
            return false
        case .batterySettings, .loginItemsSettings, .softwareUpdate, .accessibilityDisplay, .activityMonitor:
            return true
        }
    }

    var title: String {
        switch self {
        case .batterySettings: return L("Open Battery Settings")
        case .loginItemsSettings: return L("Open Login Items & Extensions")
        case .softwareUpdate: return L("Open Software Update")
        case .accessibilityDisplay: return L("Open Display Settings")
        case .activityMonitor: return L("Open Activity Monitor")
        case .healthCPU: return L("Open CPU in Mac Health")
        case .healthMemory: return L("Open Memory in Mac Health")
        case .healthDisk: return L("Open Disk in Mac Health")
        case .diskCleanup: return L("Open Disk Cleanup")
        case .loginItems: return L("Open Login Items")
        case .maintenance: return L("Open Maintenance")
        }
    }
}

struct OptimizeCheck: Identifiable, Sendable, Equatable {
    var id: String
    var title: String
    var value: String
    var detail: String
    var status: OptimizeStatus
    var route: OptimizeRoute?
}

// MARK: - Safe user-level refresh tasks

enum SystemRefreshTaskKind: String, CaseIterable, Identifiable, Sendable {
    case quickLookCache
    case directoryServiceCache
    case launchServicesUser
    case userFontCache

    var id: String { rawValue }

    var title: String {
        switch self {
        case .quickLookCache: return L("Reset Quick Look thumbnail cache")
        case .directoryServiceCache: return L("Flush user Directory Service cache")
        case .launchServicesUser: return L("Rebuild user Launch Services database")
        case .userFontCache: return L("Reset user font cache")
        }
    }

    var detail: String {
        switch self {
        case .quickLookCache:
            return L("Clears stuck or bloated Finder preview thumbnails. macOS rebuilds them automatically on demand.")
        case .directoryServiceCache:
            return L("Clears user-level DNS and directory cache entries. Restarting the system mDNSResponder requires administrator rights and is never run here.")
        case .launchServicesUser:
            return L("Refreshes the user-domain Open With menu and file-type associations without administrator rights.")
        case .userFontCache:
            return L("Clears your account's font cache to fix garbled or missing font previews. System font caches stay untouched.")
        }
    }

    var commandDisplay: String {
        switch self {
        case .quickLookCache: return "qlmanage -r cache"
        case .directoryServiceCache: return "dscacheutil -flushcache"
        case .launchServicesUser: return "lsregister -r -domain user"
        case .userFontCache: return "atsutil databases -removeUser"
        }
    }

    var symbol: String {
        switch self {
        case .quickLookCache: return "eye.circle.fill"
        case .directoryServiceCache: return "network"
        case .launchServicesUser: return "square.grid.2x2"
        case .userFontCache: return "textformat"
        }
    }
}

/// Optional already-scanned inputs passed from a Global Scan so Optimize does
/// not traverse caches, logs and LaunchAgents a second time.
struct OptimizeScanReuse: Sendable {
    var diskReport: ScanReport?
    var invalidAgents: [ScanItem]?
    var userLaunchAgents: [LoginRecord]?
}

struct OptimizeSystemTask: Identifiable, Hashable, Sendable {
    var kind: SystemRefreshTaskKind
    var id: String { kind.rawValue }
    var title: String { kind.title }
    var detail: String { kind.detail }
    var commandDisplay: String { kind.commandDisplay }
    var symbol: String { kind.symbol }

    static var all: [OptimizeSystemTask] {
        SystemRefreshTaskKind.allCases.map { OptimizeSystemTask(kind: $0) }
    }
}

// MARK: - Snapshot, Plan and Outcome

struct OptimizeSnapshot: Sendable {
    var scannedAt: Date
    var duration: TimeInterval
    var checks: [OptimizeCheck]
    var heavyApps: [ProcessReading]
    var startupAgents: [LoginRecord]
    var cleanupItems: [ScanItem]
    var trashBytes: Int64
    var trashCount: Int
    var localSnapshotCount: Int?
    var systemTasks: [OptimizeSystemTask]
    var skipped: [SkippedItem]
    var notes: [String]
    var healthReading: HealthSnapshot?

    var attentionCount: Int {
        checks.filter { $0.status == .attention || $0.status == .critical }.count
    }

    var goodCount: Int {
        checks.filter { $0.status == .good }.count
    }

    var evaluatedCount: Int {
        checks.filter { $0.status != .info }.count
    }

    var reclaimableBytes: Int64 {
        cleanupItems.reduce(0) { $0 + $1.size }
    }

    var backgroundAppMemoryBytes: UInt64 {
        heavyApps.filter { !$0.isFrontmost }.reduce(0) { $0 + $1.memoryBytes }
    }

    var firstUnreadable: SkippedItem? {
        skipped.first { $0.unreadable == true }
    }

    var coverageNote: String? {
        firstUnreadable == nil ? nil : L("Partial scan")
    }
}

struct OptimizePlan: Identifiable {
    var id = UUID()
    var apps: [ProcessReading]
    var agents: [LoginRecord]
    var cleanupItems: [ScanItem]
    var systemTasks: [OptimizeSystemTask]

    var totalActions: Int {
        apps.count + agents.count + cleanupItems.count + systemTasks.count
    }

    var estimatedCleanupBytes: Int64 {
        cleanupItems.reduce(0) { $0 + $1.size }
    }

    var estimatedAppMemoryBytes: UInt64 {
        apps.reduce(0) { $0 + $1.memoryBytes }
    }

    var includesFrontmostApp: Bool {
        apps.contains { $0.isFrontmost }
    }
}

struct OptimizeOutcome: Identifiable, Sendable {
    var id = UUID()
    var title: String
    var message: String
    var results: [ItemResult]
    var memoryUsedBefore: UInt64?
    var memoryUsedAfter: UInt64?
    var memoryPressureBefore: MemoryPressureLevel?
    var memoryPressureAfter: MemoryPressureLevel?
    var freeSpaceBefore: Int64?
    var freeSpaceAfter: Int64?
    var appsQuit: Int
    var agentsDisabled: Int
    var itemsTrashed: Int
    var bytesTrashed: Int64
    var tasksRun: Int

    var successCount: Int { results.filter { $0.success }.count }
    var skippedCount: Int { results.filter { $0.skipped }.count }
    var failureCount: Int { results.filter { !$0.success && !$0.skipped }.count }
}

// MARK: - Safe automatic cleanup for broken personal LaunchAgents

/// A deliberately narrow, testable policy for the one cleanup class Purr may
/// apply without a click. Only a non-informational personal LaunchAgent that
/// the scanner proved cannot start, is a regular direct child of
/// `~/Library/LaunchAgents`, and still matches its scan fingerprint qualifies.
/// Active agents, app-owned paths, system daemons and ignored files never do.
enum StartupAgentAutoCleanup {
    static func candidates(from items: [ScanItem], ignoreList: [String]) -> [ScanItem] {
        let root = FileSafety.canonicalPath(AppPaths.launchAgents.path)
        return items.filter { item in
            guard item.category == .invalidLaunchAgent,
                  item.scope == .maintenance,
                  !item.isInformational,
                  !item.isProtected,
                  item.url.pathExtension.lowercased() == "plist",
                  !FileSafety.isSymbolicLink(item.url)
            else { return false }
            let parent = FileSafety.canonicalPath(item.url.deletingLastPathComponent().path)
            guard parent == root else { return false }
            guard FileSafety.validate(item, scope: .maintenance, ignoreList: ignoreList) == nil else { return false }
            // Re-read the definition instead of trusting the scan verdict: a
            // program on an unmounted volume or an app-bundle-relative
            // BundleProgram is not proof that the agent is broken.
            return isDefinitelyInvalid(at: item.url)
        }
    }

    /// Re-evaluates the narrow "cannot start" verdict right before automatic
    /// action. Anything ambiguous stays for manual review.
    static func isDefinitelyInvalid(at url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let parsed = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let plist = parsed as? [String: Any]
        else { return false }
        let label = (plist["Label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if label.isEmpty { return true }
        // SMAppService agents may locate their executable relative to an app
        // bundle. Without the bundle we cannot prove the path is missing.
        if let bundleProgram = plist["BundleProgram"] as? String,
           !bundleProgram.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        let program = (plist["Program"] as? String)
            ?? ((plist["ProgramArguments"] as? [String])?.first)
        guard let program, !program.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return true
        }
        let expanded = (program as NSString).expandingTildeInPath
        // A relative ProgramArguments path is resolved through the standard
        // executable search path, so its absence is not proof of breakage.
        guard expanded.hasPrefix("/") else { return false }
        let resolved = URL(fileURLWithPath: expanded).standardizedFileURL.path
        if FileManager.default.fileExists(atPath: resolved) { return false }
        // A missing path below a volume or network mount may simply mean that
        // the volume is disconnected. Leave it in the report for review.
        for root in ["/Volumes", "/Network", "/net"]
        where resolved == root || resolved.hasPrefix(root + "/") {
            return false
        }
        // Only clean up a missing program on the startup volume's ordinary
        // install locations. An unfamiliar mount point cannot tell us whether
        // its volume is simply disconnected.
        let canonical = FileSafety.canonicalPath(resolved)
        let trustedRoots = ["/Applications", "/Library", "/System", "/usr", "/bin", "/sbin", "/opt", "/private", "/Users"]
        guard trustedRoots.contains(where: { canonical == $0 || canonical.hasPrefix($0 + "/") }) else {
            return false
        }
        // An app that is reinstalling and still has its bundle on disk owns
        // this missing path. The scanner treats it as informational already;
        // recheck here in case the bundle reappeared after the scan.
        if let bundle = MaintenanceScanner.enclosingAppBundle(resolved),
           FileManager.default.fileExists(atPath: bundle.path) {
            return false
        }
        return true
    }

    /// Active jobs and a job registered from another plist with the same label
    /// are never touched. `bootout` takes a label, not a path, so an active
    /// label must stop the automatic path completely.
    static func isLoadedUserAgent(at url: URL) -> Bool {
        guard ProcessInfo.processInfo.environment["PURR_HOME"] == nil else { return false }
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let label = (plist["Label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !label.isEmpty
        else { return false }
        return LoginItemsScanner.launchctlLoaded(label: label)
    }

    /// Best-effort unload first, as the manual Optimize path does, then move
    /// only candidates that still pass every check to the Trash. Trash keeps
    /// them restorable.
    static func clean(
        _ candidates: [ScanItem],
        ignoreList: [String],
        isLoaded: @escaping @Sendable (URL) -> Bool = { StartupAgentAutoCleanup.isLoadedUserAgent(at: $0) },
        shouldContinue: @escaping @Sendable () -> Bool = { true }
    ) -> OperationOutcome {
        var eligible: [ScanItem] = []
        for item in candidates {
            guard shouldContinue() else { break }
            guard !FileSafety.isSymbolicLink(item.url),
                  FileSafety.validate(item, scope: .maintenance, ignoreList: ignoreList) == nil,
                  isDefinitelyInvalid(at: item.url),
                  !isLoaded(item.url)
            else { continue }
            eligible.append(item)
        }
        var prepared: [ScanItem] = []
        for item in eligible {
            guard shouldContinue() else { break }
            guard FileSafety.validate(item, scope: .maintenance, ignoreList: ignoreList) == nil else { continue }
            LoginItemsScanner.unloadUserLaunchAgent(at: item.url)
            prepared.append(item)
        }
        return FileSafety.moveToTrash(prepared, scope: .maintenance, ignoreList: ignoreList)
    }
}

// MARK: - Model

@MainActor
final class OptimizeModel: ObservableObject {
    let settings: AppSettings
    let ignoreList: IgnoreListStore
    let history: HistoryStore
    let health: HealthModel

    @Published var snapshot: OptimizeSnapshot?
    @Published var isScanning = false
    @Published var isWorking = false
    @Published var progress: Double = 0
    @Published var phase: String = ""
    @Published var selectedAppPIDs: Set<pid_t> = []
    @Published var selectedAgentIDs: Set<String> = []
    @Published var selectedCleanupIDs: Set<String> = []
    @Published var selectedTaskIDs: Set<String> = []
    @Published var pendingPlan: OptimizePlan?
    @Published var outcome: OptimizeOutcome?
    @Published var toast: String?
    @Published var lastScan: Date?

    private var scanTask: Task<Void, Never>?
    private var cancelFlag = CancelFlag()
    private var toastTask: Task<Void, Never>?

    init(settings: AppSettings, ignoreList: IgnoreListStore, history: HistoryStore, health: HealthModel) {
        self.settings = settings
        self.ignoreList = ignoreList
        self.history = history
        self.health = health
    }

    // MARK: - Scanning

    func startScan(reusing: OptimizeScanReuse? = nil) {
        scanTask?.cancel()
        scanTask = Task { await runScan(reusing: reusing) }
    }

    func runScan(reusing: OptimizeScanReuse? = nil) async {
        cancelFlag.cancel()
        let flag = CancelFlag()
        cancelFlag = flag
        isScanning = true
        progress = 0.05
        phase = L("Checking Mac performance…")

        // Ensure we have a recent live health snapshot for CPU, memory, swap, disk and apps.
        if health.snapshot == nil || Date().timeIntervalSince(health.snapshot?.readAt ?? .distantPast) > 8 {
            await health.refreshNow()
        }
        guard cancelFlag === flag else { return }
        guard !flag.isCancelled else {
            isScanning = false
            progress = 0
            phase = L("Scan cancelled")
            return
        }

        let liveHealth = health.snapshot
        let ignore = ignoreList.paths
        let extraApps = settings.extraAppFolders
        let relay = ScanProgressRelay { update in
            Task { @MainActor in
                guard self.cancelFlag === flag, !flag.isCancelled, self.isScanning else { return }
                self.progress = max(0.05, min(0.99, update.fraction))
                self.phase = update.message
            }
        }

        let result = await Task.detached(priority: .userInitiated) {
            OptimizeScanner.scan(
                health: liveHealth,
                ignoreList: ignore,
                extraAppFolders: extraApps,
                reusing: reusing,
                progress: { relay.send($0) },
                cancelled: { flag.isCancelled }
            )
        }.value

        guard cancelFlag === flag else { return }
        guard !flag.isCancelled else {
            isScanning = false
            progress = 0
            phase = L("Scan cancelled")
            return
        }

        snapshot = result
        lastScan = result.scannedAt
        settings.lastScan = result.scannedAt
        // Selections always start empty.
        deselectAll()
        if settings.autoCleanBrokenStartupAgents {
            await cleanBrokenStartupAgentsAutomatically(ignoreList: ignore, shouldContinue: { !flag.isCancelled })
        }
        guard cancelFlag === flag, !flag.isCancelled else { return }
        isScanning = false
        progress = 1
        phase = L("Check complete")
    }

    /// Applies only the narrow `StartupAgentAutoCleanup` policy. The regular
    /// review-first flow is unchanged for apps, active agents, caches and logs.
    func cleanBrokenStartupAgentsAutomatically(
        ignoreList: [String],
        shouldContinue: @escaping @Sendable () -> Bool = { true }
    ) async {
        guard var current = snapshot else { return }
        // Optimize and Maintenance run together in a global scan. A file may
        // already have been moved by the other module after this scan read it.
        let vanishedPaths = Set(current.cleanupItems.filter { item in
            item.category == .invalidLaunchAgent && item.scope == .maintenance
                && !FileSafety.existsIncludingSymlink(item.url)
        }.map(\.path))
        if !vanishedPaths.isEmpty {
            current.cleanupItems.removeAll { vanishedPaths.contains($0.path) }
        }
        let candidates = StartupAgentAutoCleanup.candidates(from: current.cleanupItems, ignoreList: ignoreList)
        guard !candidates.isEmpty else {
            if !vanishedPaths.isEmpty {
                recomputeDiagnostics(&current)
                snapshot = current
            }
            return
        }
        let outcome = await Task.detached(priority: .userInitiated) {
            StartupAgentAutoCleanup.clean(candidates, ignoreList: ignoreList, shouldContinue: shouldContinue)
        }.value
        guard snapshot?.scannedAt == current.scannedAt else { return }

        // A concurrent Maintenance scan may already have moved a candidate.
        // Treat a candidate that is gone as handled, without claiming its move.
        let gone = candidates.filter { !FileSafety.existsIncludingSymlink($0.url) }
        let gonePaths = Set(gone.map(\.path))
        guard !gonePaths.isEmpty else {
            if !vanishedPaths.isEmpty {
                recomputeDiagnostics(&current)
                snapshot = current
            }
            if outcome.failureCount > 0 {
                toast(L("Some broken startup agents could not be moved to the Trash."))
            }
            return
        }

        current.cleanupItems.removeAll { gonePaths.contains($0.path) }
        let moved = outcome.results.filter { $0.success && gonePaths.contains($0.path) }
        if !moved.isEmpty {
            let movedBytes = moved.reduce(Int64(0)) { $0 + $1.bytes }
            current.trashBytes += movedBytes
            current.trashCount += moved.count
            current.notes.append(moved.count == 1
                ? L("1 broken startup agent was moved to the Trash automatically.")
                : L("%d broken startup agents were moved to the Trash automatically.", moved.count))
            let movedOutcome = OperationOutcome(
                title: L("Automatic startup cleanup"),
                message: moved.count == 1
                    ? L("1 broken startup agent was moved to the Trash automatically.")
                    : L("%d broken startup agents were moved to the Trash automatically.", moved.count),
                results: moved,
                bytes: movedBytes
            )
            history.record(
                module: .optimize,
                actionKey: "Automatic startup cleanup",
                outcome: movedOutcome,
                detail: Fmt.items(moved.count),
                movedToTrash: true
            )
            toast(moved.count == 1
                ? L("Moved 1 broken startup agent to the Trash.")
                : L("Moved %d broken startup agents to the Trash.", moved.count))
        }
        recomputeDiagnostics(&current)
        snapshot = current

        let remainingFailure = outcome.results.contains { result in
            !result.success && !result.skipped && FileSafety.existsIncludingSymlink(URL(fileURLWithPath: result.path))
        }
        if remainingFailure {
            toast(L("Some broken startup agents could not be moved to the Trash."))
        }
    }

    private func recomputeDiagnostics(_ current: inout OptimizeSnapshot) {
        let invalidCount = current.cleanupItems.filter { $0.category == .invalidLaunchAgent }.count
        current.checks = OptimizeScanner.evaluateChecks(OptimizeScanner.DiagnosticInput(
            health: current.healthReading ?? health.snapshot,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalState: ProcessInfo.processInfo.thermalState,
            uptime: ProcessInfo.processInfo.systemUptime,
            enabledUserAgents: current.startupAgents.count,
            invalidAgents: invalidCount,
            reclaimableBytes: current.reclaimableBytes,
            trashBytes: current.trashBytes,
            localSnapshotCount: current.localSnapshotCount,
            heavyApps: current.heavyApps
        ))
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

    // MARK: - Selection

    var selectedApps: [ProcessReading] {
        (snapshot?.heavyApps ?? []).filter { selectedAppPIDs.contains($0.pid) && $0.canManage && !$0.isOwnProcess }
    }

    var selectedAgents: [LoginRecord] {
        (snapshot?.startupAgents ?? []).filter { selectedAgentIDs.contains($0.id) && $0.manageability == .manageable && $0.enabled == true }
    }

    var selectedCleanupItems: [ScanItem] {
        (snapshot?.cleanupItems ?? []).filter { selectedCleanupIDs.contains($0.id) && !$0.isInformational && !$0.isProtected }
    }

    var selectedTasks: [OptimizeSystemTask] {
        (snapshot?.systemTasks ?? []).filter { selectedTaskIDs.contains($0.id) }
    }

    var selectedCount: Int {
        selectedApps.count + selectedAgents.count + selectedCleanupItems.count + selectedTasks.count
    }

    var selectedCleanupBytes: Int64 {
        selectedCleanupItems.reduce(0) { $0 + $1.size }
    }

    var selectedAppMemoryBytes: UInt64 {
        selectedApps.reduce(0) { $0 + $1.memoryBytes }
    }

    func toggleApp(_ process: ProcessReading) {
        guard process.canManage, !process.isOwnProcess else { return }
        if selectedAppPIDs.contains(process.pid) {
            selectedAppPIDs.remove(process.pid)
        } else {
            selectedAppPIDs.insert(process.pid)
        }
    }

    func toggleAgent(_ record: LoginRecord) {
        guard record.manageability == .manageable, record.enabled == true else { return }
        if selectedAgentIDs.contains(record.id) {
            selectedAgentIDs.remove(record.id)
        } else {
            selectedAgentIDs.insert(record.id)
        }
    }

    func toggleCleanupItem(_ item: ScanItem) {
        guard !item.isInformational, !item.isProtected else { return }
        if selectedCleanupIDs.contains(item.id) {
            selectedCleanupIDs.remove(item.id)
        } else {
            selectedCleanupIDs.insert(item.id)
        }
    }

    func toggleTask(_ task: OptimizeSystemTask) {
        if selectedTaskIDs.contains(task.id) {
            selectedTaskIDs.remove(task.id)
        } else {
            selectedTaskIDs.insert(task.id)
        }
    }

    /// Selects only non-disruptive cleanup items (caches, old logs, crash
    /// reports, temporary files and invalid LaunchAgents that move to the Trash).
    /// Never auto-selects running apps or active startup agents.
    func selectableCleanupItems(query: String = "") -> [ScanItem] {
        guard let snapshot else { return [] }
        return filteredCleanupItems(from: snapshot.cleanupItems, query: query)
            .filter { !$0.isInformational && !$0.isProtected }
    }

    func allCleanupSelected(query: String = "") -> Bool {
        let ids = Set(selectableCleanupItems(query: query).map(\.id))
        return !ids.isEmpty && ids.isSubset(of: selectedCleanupIDs)
    }

    func selectSafeCleanup(query: String = "") {
        selectedCleanupIDs.formUnion(selectableCleanupItems(query: query).map(\.id))
    }

    func selectAllCleanup(query: String = "") {
        selectSafeCleanup(query: query)
    }

    func deselectVisibleCleanup(query: String = "") {
        selectedCleanupIDs.subtract(selectableCleanupItems(query: query).map(\.id))
    }

    func clearCleanupSelection() {
        selectedCleanupIDs = []
    }

    func selectableApps(query: String = "") -> [ProcessReading] {
        guard let snapshot else { return [] }
        return filteredApps(from: snapshot.heavyApps, query: query)
            .filter { $0.canManage && !$0.isOwnProcess }
    }

    func allAppsSelected(query: String = "") -> Bool {
        let ids = Set(selectableApps(query: query).map(\.pid))
        return !ids.isEmpty && ids.isSubset(of: selectedAppPIDs)
    }

    func selectAllApps(query: String = "") {
        selectedAppPIDs.formUnion(selectableApps(query: query).map(\.pid))
    }

    func deselectVisibleApps(query: String = "") {
        selectedAppPIDs.subtract(selectableApps(query: query).map(\.pid))
    }

    func selectBackgroundApps(query: String = "") {
        guard let snapshot else { return }
        let apps = filteredApps(from: snapshot.heavyApps, query: query)
        selectedAppPIDs = Set(apps.filter { !$0.isFrontmost && $0.canManage && !$0.isOwnProcess }.map(\.pid))
    }

    func clearAppSelection() {
        selectedAppPIDs = []
    }

    func selectableAgents(query: String = "") -> [LoginRecord] {
        guard let snapshot else { return [] }
        return filteredAgents(from: snapshot.startupAgents, query: query)
            .filter { $0.manageability == .manageable && $0.enabled == true }
    }

    func allAgentsSelected(query: String = "") -> Bool {
        let ids = Set(selectableAgents(query: query).map(\.id))
        return !ids.isEmpty && ids.isSubset(of: selectedAgentIDs)
    }

    func selectAllAgents(query: String = "") {
        selectedAgentIDs.formUnion(selectableAgents(query: query).map(\.id))
    }

    func deselectVisibleAgents(query: String = "") {
        selectedAgentIDs.subtract(selectableAgents(query: query).map(\.id))
    }

    func clearAgentSelection() {
        selectedAgentIDs = []
    }

    func filteredTasks(from tasks: [OptimizeSystemTask], query: String) -> [OptimizeSystemTask] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return tasks }
        return tasks.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.detail.localizedCaseInsensitiveContains(q)
                || $0.commandDisplay.localizedCaseInsensitiveContains(q)
        }
    }

    func visibleTasks(query: String = "") -> [OptimizeSystemTask] {
        guard let snapshot else { return [] }
        return filteredTasks(from: snapshot.systemTasks, query: query)
    }

    func allTasksSelected(query: String = "") -> Bool {
        let ids = Set(visibleTasks(query: query).map(\.id))
        return !ids.isEmpty && ids.isSubset(of: selectedTaskIDs)
    }

    func selectAllTasks(query: String = "") {
        selectedTaskIDs.formUnion(visibleTasks(query: query).map(\.id))
    }

    func deselectVisibleTasks(query: String = "") {
        selectedTaskIDs.subtract(visibleTasks(query: query).map(\.id))
    }

    func clearTaskSelection() {
        selectedTaskIDs = []
    }

    func deselectVisible(query: String) {
        deselectVisibleApps(query: query)
        deselectVisibleAgents(query: query)
        deselectVisibleCleanup(query: query)
        deselectVisibleTasks(query: query)
    }

    func deselectAll() {
        selectedAppPIDs = []
        selectedAgentIDs = []
        selectedCleanupIDs = []
        selectedTaskIDs = []
    }

    func filteredApps(from apps: [ProcessReading], query: String) -> [ProcessReading] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return apps }
        return apps.filter {
            $0.displayName.localizedCaseInsensitiveContains(q)
                || ($0.bundleID ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    func filteredAgents(from agents: [LoginRecord], query: String) -> [LoginRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return agents }
        return agents.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.publisher.localizedCaseInsensitiveContains(q)
                || $0.identifier.localizedCaseInsensitiveContains(q)
        }
    }

    func filteredCleanupItems(from items: [ScanItem], query: String) -> [ScanItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return items }
        return items.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.path.localizedCaseInsensitiveContains(q)
                || $0.category.title.localizedCaseInsensitiveContains(q)
                || $0.location.localizedCaseInsensitiveContains(q)
        }
    }

    func removeFromReport(_ item: ScanItem) {
        guard var current = snapshot else { return }
        let root = FileSafety.canonicalPathPreservingLastComponent(item.url.standardizedFileURL.path)
        let removedIDs = Set(current.cleanupItems.filter { candidate in
            candidate.id == item.id || FileSafety.isInsideCaseInsensitive(FileSafety.canonicalPathPreservingLastComponent(candidate.url.standardizedFileURL.path), root: root)
        }.map(\.id))
        current.cleanupItems.removeAll { removedIDs.contains($0.id) }
        recomputeDiagnostics(&current)
        snapshot = current
        selectedCleanupIDs.subtract(removedIDs)
    }

    // MARK: - Execution

    func requestOptimize() {
        let plan = OptimizePlan(
            apps: selectedApps,
            agents: selectedAgents,
            cleanupItems: selectedCleanupItems,
            systemTasks: selectedTasks
        )
        guard plan.totalActions > 0 else {
            toast(L("Select at least one optimization first."))
            return
        }
        pendingPlan = plan
    }

    func performConfirmed(_ plan: OptimizePlan) {
        guard !isWorking, plan.totalActions > 0 else { return }
        pendingPlan = nil
        isWorking = true

        let memoryBefore = health.snapshot?.memory.usedBytes
        let pressureBefore = health.snapshot?.memory.pressure
        let freeSpaceBefore = FileSafety.freeSpace()
        let ignore = ignoreList.paths

        Task {
            let execution = await Task.detached(priority: .userInitiated) { () -> (
                results: [ItemResult],
                trashResults: [ItemResult],
                nonTrashResults: [ItemResult],
                quitPIDs: Set<pid_t>,
                disabledAgentIDs: Set<String>,
                trashedPaths: Set<String>,
                appsQuit: Int,
                agentsDisabled: Int,
                itemsTrashed: Int,
                bytesTrashed: Int64,
                tasksRun: Int
            ) in
                var allResults: [ItemResult] = []
                var trashResults: [ItemResult] = []
                var nonTrashResults: [ItemResult] = []
                var quitPIDs = Set<pid_t>()
                var disabledAgentIDs = Set<String>()
                var trashedPaths = Set<String>()
                var appsQuit = 0
                var agentsDisabled = 0
                var itemsTrashed = 0
                var bytesTrashed: Int64 = 0
                var tasksRun = 0

                // 1. Quit selected apps gracefully with PID/identity revalidation.
                for app in plan.apps {
                    let result = ProcessActions.quit(app, force: false)
                    let item = ItemResult(
                        path: app.path ?? "pid \(app.pid)",
                        name: app.displayName,
                        category: .app,
                        success: result.0,
                        skipped: false,
                        message: result.1,
                        bytes: 0
                    )
                    allResults.append(item)
                    nonTrashResults.append(item)
                    if result.0 {
                        appsQuit += 1
                        quitPIDs.insert(app.pid)
                    }
                }

                // 2. Reversibly disable selected user LaunchAgents.
                for agent in plan.agents {
                    let result = LoginItemsScanner.setEnabled(agent, enabled: false)
                    let item = ItemResult(
                        path: agent.path ?? agent.identifier,
                        name: agent.name,
                        category: .loginItem,
                        success: result.0,
                        skipped: false,
                        message: result.1,
                        bytes: 0
                    )
                    allResults.append(item)
                    nonTrashResults.append(item)
                    if result.0 {
                        agentsDisabled += 1
                        disabledAgentIDs.insert(agent.id)
                    }
                }

                // 3. Move selected caches/logs/temp files and invalid LaunchAgents to Trash.
                let diskItems = plan.cleanupItems.filter { $0.scope == .diskCleanup || $0.scope == .none }
                let maintenanceItems = plan.cleanupItems.filter { $0.scope == .maintenance }

                if !maintenanceItems.isEmpty {
                    for item in maintenanceItems where item.category == .invalidLaunchAgent || item.category == .appLaunchAgent {
                        if FileSafety.validate(item, scope: .maintenance, ignoreList: ignore) == nil {
                            LoginItemsScanner.unloadUserLaunchAgent(at: item.url)
                        }
                    }
                    let outcome = FileSafety.moveToTrash(maintenanceItems, scope: .maintenance, ignoreList: ignore)
                    allResults.append(contentsOf: outcome.results)
                    trashResults.append(contentsOf: outcome.results)
                    for res in outcome.results where res.success {
                        itemsTrashed += 1
                        bytesTrashed += res.bytes
                        trashedPaths.insert(res.path)
                    }
                }

                if !diskItems.isEmpty {
                    let outcome = FileSafety.moveToTrash(diskItems, scope: .diskCleanup, ignoreList: ignore)
                    allResults.append(contentsOf: outcome.results)
                    trashResults.append(contentsOf: outcome.results)
                    for res in outcome.results where res.success {
                        itemsTrashed += 1
                        bytesTrashed += res.bytes
                        trashedPaths.insert(res.path)
                    }
                }

                // 4. Run safe, non-admin user cache refresh tasks.
                for task in plan.systemTasks {
                    let result = OptimizeScanner.runSystemTask(task.kind)
                    let item = ItemResult(
                        path: task.commandDisplay,
                        name: task.title,
                        category: nil,
                        success: result.0,
                        skipped: false,
                        message: result.1,
                        bytes: 0
                    )
                    allResults.append(item)
                    nonTrashResults.append(item)
                    if result.0 { tasksRun += 1 }
                }

                return (
                    allResults, trashResults, nonTrashResults,
                    quitPIDs, disabledAgentIDs, trashedPaths,
                    appsQuit, agentsDisabled, itemsTrashed, bytesTrashed, tasksRun
                )
            }.value

            // Give macOS a moment to reclaim memory from quit apps before measuring.
            if execution.appsQuit > 0 {
                try? await Task.sleep(nanoseconds: 1_400_000_000)
            }
            await health.refreshNow()

            let memoryAfter = health.snapshot?.memory.usedBytes
            let pressureAfter = health.snapshot?.memory.pressure
            let freeSpaceAfter = FileSafety.freeSpace()

            // Remove completed items from the current snapshot and recompute diagnostics.
            if var current = snapshot {
                current.heavyApps.removeAll { execution.quitPIDs.contains($0.pid) }
                current.startupAgents.removeAll { execution.disabledAgentIDs.contains($0.id) }
                current.cleanupItems.removeAll { execution.trashedPaths.contains($0.path) }
                current.trashBytes += execution.bytesTrashed
                current.trashCount += execution.itemsTrashed
                current.healthReading = health.snapshot
                recomputeDiagnostics(&current)
                snapshot = current
            }

            selectedAppPIDs.subtract(execution.quitPIDs)
            selectedAgentIDs.subtract(execution.disabledAgentIDs)
            if let current = snapshot {
                let validCleanupIDs = Set(current.cleanupItems.map(\.id))
                selectedCleanupIDs.formIntersection(validCleanupIDs)
            }
            selectedTaskIDs.removeAll()

            // Build honest summary message.
            var parts: [String] = []
            if execution.appsQuit > 0 {
                parts.append(execution.appsQuit == 1 ? L("1 app quit") : L("%d apps quit", execution.appsQuit))
            }
            if execution.agentsDisabled > 0 {
                parts.append(execution.agentsDisabled == 1 ? L("1 startup agent disabled") : L("%d startup agents disabled", execution.agentsDisabled))
            }
            if execution.itemsTrashed > 0 {
                parts.append(execution.itemsTrashed == 1
                    ? L("1 item moved to Trash (%@)", Fmt.bytes(execution.bytesTrashed))
                    : L("%d items moved to Trash (%@)", execution.itemsTrashed, Fmt.bytes(execution.bytesTrashed)))
            }
            if execution.tasksRun > 0 {
                parts.append(execution.tasksRun == 1 ? L("1 user cache refreshed") : L("%d user caches refreshed", execution.tasksRun))
            }
            let summaryMessage = parts.isEmpty
                ? L("No optimizations could be applied. Review the item results below.")
                : parts.joined(separator: " · ") + "."

            let builtOutcome = OptimizeOutcome(
                title: L("Optimization complete"),
                message: summaryMessage,
                results: execution.results,
                memoryUsedBefore: memoryBefore,
                memoryUsedAfter: memoryAfter,
                memoryPressureBefore: pressureBefore,
                memoryPressureAfter: pressureAfter,
                freeSpaceBefore: execution.itemsTrashed > 0 ? freeSpaceBefore : nil,
                freeSpaceAfter: execution.itemsTrashed > 0 ? freeSpaceAfter : nil,
                appsQuit: execution.appsQuit,
                agentsDisabled: execution.agentsDisabled,
                itemsTrashed: execution.itemsTrashed,
                bytesTrashed: execution.bytesTrashed,
                tasksRun: execution.tasksRun
            )

            // Record Trash and non-Trash actions cleanly so Overview's moved-to-Trash total stays honest.
            if !execution.trashResults.isEmpty {
                let trashOp = OperationOutcome(
                    title: L("Optimize Mac"),
                    message: summaryMessage,
                    results: execution.trashResults,
                    bytes: execution.bytesTrashed
                )
                history.record(module: .optimize, actionKey: "Optimize cleanup", outcome: trashOp, detail: Fmt.items(execution.itemsTrashed), movedToTrash: true)
            }
            if !execution.nonTrashResults.isEmpty {
                let nonTrashOp = OperationOutcome(
                    title: L("Optimize Mac"),
                    message: summaryMessage,
                    results: execution.nonTrashResults,
                    bytes: 0
                )
                history.record(module: .optimize, actionKey: "Optimize Mac", outcome: nonTrashOp, detail: summaryMessage, movedToTrash: false)
            }

            isWorking = false
            outcome = builtOutcome

            if builtOutcome.successCount > 0 {
                SoundPlayer.playSuccess(enabled: settings.soundEnabled, name: settings.soundName)
            }
            if builtOutcome.failureCount > 0 {
                toast(L("Some optimizations could not be completed."))
            }
        }
    }

    // MARK: - Routes

    func open(_ route: OptimizeRoute, app: AppModel) {
        switch route {
        case .batterySettings:
            SystemActions.openSettings(.battery)
        case .loginItemsSettings:
            SystemActions.openSettings(.loginItems)
        case .softwareUpdate:
            _ = SystemActions.open("x-apple.systempreferences:com.apple.Software-Update-Settings.extension")
        case .accessibilityDisplay:
            if !SystemActions.open("x-apple.systempreferences:com.apple.Accessibility-Settings.extension?Seeing_Display") {
                _ = SystemActions.open("x-apple.systempreferences:com.apple.Accessibility-Settings.extension")
            }
        case .activityMonitor:
            SystemActions.openFolder(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
        case .healthCPU:
            app.select(.health)
            app.health.page = .cpu
        case .healthMemory:
            app.select(.health)
            app.health.page = .memory
        case .healthDisk:
            app.select(.health)
            app.health.page = .disk
        case .diskCleanup:
            app.select(.disk)
        case .loginItems:
            app.select(.loginItems)
        case .maintenance:
            app.select(.maintenance)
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
