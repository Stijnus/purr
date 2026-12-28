import Foundation
import SwiftUI
import AppKit
import Combine

enum UpdateUIState: Equatable {
    case idle
    case checking
    case upToDate(String)
    case available(UpdateFeed)
    case downloading(UpdateFeed, progress: Double, status: String)
    case readyToInstall(StagedUpdate)
    case installing(UpdateFeed)
    case notConfigured
    case failed(String, feed: UpdateFeed? = nil)

    var feed: UpdateFeed? {
        switch self {
        case .available(let feed), .downloading(let feed, _, _), .installing(let feed):
            return feed
        case .readyToInstall(let staged):
            return staged.feed
        case .failed(_, let feed):
            return feed
        default:
            return nil
        }
    }

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    var message: String {
        switch self {
        case .idle: return ""
        case .checking: return L("Checking…")
        case .upToDate: return L("You are up to date.")
        case .available(let feed): return L("A newer version is available.") + " \(feed.version)"
        case .downloading(_, _, let status): return status
        case .readyToInstall(let staged): return L("Purr %@ is verified and ready to install.", staged.feed.version)
        case .installing(let feed): return L("Installing Purr %@ and relaunching…", feed.version)
        case .notConfigured: return L("No signed release feed is configured. Add a feed URL and its Ed25519 public key to enable update checks.")
        case .failed(let reason, _): return reason
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    let settings: AppSettings
    let ignoreList: IgnoreListStore
    let history: HistoryStore

    let disk: DiskCleanupModel
    let optimize: OptimizeModel
    let maintenance: MaintenanceModel
    let uninstaller: UninstallerModel
    let updater: UpdaterModel
    let power: PowerModel
    let security: SecurityModel
    let extensions: ExtensionsModel
    let loginItems: LoginItemsModel
    let privacy: PrivacyModel
    let organizer: OrganizerModel
    let aiHelper: AIHelperModel
    let permanentDelete: PermanentDeleteModel
    let health: HealthModel
    let menuBar: MenuBarController
    let trashWatcher = TrashWatcher()

    static weak var current: AppModel?
    var openMainWindowHandler: (() -> Void)?

    @Published var selectedModule: ModuleID = .overview
    @Published var searchText = ""
    @Published var searchFocusRequest = UUID()
    @Published var showSettings = false
    @Published var requestedSettingsTab: SettingsView.SettingsTab?
    @Published var showAbout = false
    @Published var showHelp = false
    @Published var isGlobalScanning = false
    @Published var globalProgress: Double = 0
    @Published var globalPhase = ""
    @Published var lastGlobalScan: Date?
    @Published var drivePrompt: VolumeInfo?
    @Published var trashedAppPrompt: TrashedAppAlert?
    @Published var toast: ToastMessage?
    @Published var updateState: UpdateUIState = .idle
    @Published var isUpdateBannerDismissed = false
    @Published var diskUsage: VolumeInfo?
    @Published private(set) var trashBytesLive: Int64?
    @Published var hasScannedThisSession = false
    @Published var loginItemStatus: String = ""
    @Published var loginItemError: String?

    private var globalTask: Task<Void, Never>?
    private var updateTask: Task<Void, Never>?
    private var updateToken = UUID()
    private var updateCancelFlag = CancelFlag()
    private var toastTask: Task<Void, Never>?
    private var latestTrashRequest = UUID()
    private var trashTask: Task<Void, Never>?
    private var mountObserver: NSObjectProtocol?
    private var unmountObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()
    private var didAutoCheckForUpdatesThisLaunch = false

    init() {
        AppPaths.migrateLegacySupportIfNeeded()
        AppPaths.cleanUpLegacySelfTestPreferences()
        let settings = AppSettings()
        let ignore = IgnoreListStore()
        let history = HistoryStore()
        self.settings = settings
        self.ignoreList = ignore
        self.history = history
        self.disk = DiskCleanupModel(settings: settings, ignoreList: ignore, history: history)
        self.maintenance = MaintenanceModel(settings: settings, ignoreList: ignore, history: history)
        self.uninstaller = UninstallerModel(settings: settings, ignoreList: ignore, history: history)
        self.updater = UpdaterModel(settings: settings, ignoreList: ignore, history: history)
        self.power = PowerModel()
        self.security = SecurityModel()
        self.extensions = ExtensionsModel(settings: settings, ignoreList: ignore)
        self.loginItems = LoginItemsModel(settings: settings, history: history)
        self.privacy = PrivacyModel(settings: settings, ignoreList: ignore, history: history)
        self.organizer = OrganizerModel(settings: settings, ignoreList: ignore, history: history)
        self.aiHelper = AIHelperModel(settings: settings)
        self.permanentDelete = PermanentDeleteModel(settings: settings, ignoreList: ignore, history: history)
        self.health = HealthModel(settings: settings, cleanupHistory: history, activity: HealthHistoryStore())
        self.optimize = OptimizeModel(settings: settings, ignoreList: ignore, history: history, health: self.health)
        self.menuBar = MenuBarController()
        self.diskUsage = FileSafety.rootVolume()
        AppModel.current = self
        self.loginItemStatus = LoginItemManager.statusText
        applyAppearance()
        aiHelper.$isPresented
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
        settings.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
                DispatchQueue.main.async {
                    self?.applyAppearance()
                    self?.loginItemStatus = LoginItemManager.statusText
                    self?.menuBar.sync()
                    self?.health.applySettings()
                    self?.syncTrashWatcher()
                }
            }
            .store(in: &cancellables)

        // Only the attention/unreadable result feeds the sidebar badge and
        // module summaries, so live socket refreshes do not redraw the window.
        security.$snapshot
            .map { snapshot in
                guard let snapshot else { return "" }
                let attentionIDs = snapshot.attentionChecks.map(\.id).joined(separator: ",")
                let unknownIDs = snapshot.unknownChecks.map(\.id).joined(separator: ",")
                return "\(snapshot.attentionCount)|\(snapshot.unknownCount)|\(attentionIDs)|\(unknownIDs)"
            }
            .removeDuplicates()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        security.$isReading
            .removeDuplicates()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        optimize.$snapshot
            .map { $0?.attentionCount }
            .removeDuplicates()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        ignoreList.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        health.$activeAlerts
            .map(\.count)
            .removeDuplicates()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        health.$snapshot
            .compactMap { $0?.rootVolume }
            .map { "\($0.totalBytes)|\($0.availableBytes)" }
            .removeDuplicates()
            .sink { [weak self] _ in self?.refreshDiskUsage() }
            .store(in: &cancellables)

        power.$isReading
            .removeDuplicates()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        Publishers.MergeMany([
            disk.$isScanning.eraseToAnyPublisher(),
            optimize.$isScanning.eraseToAnyPublisher(),
            maintenance.$isScanning.eraseToAnyPublisher(),
            uninstaller.$isScanning.eraseToAnyPublisher(),
            updater.$isScanning.eraseToAnyPublisher(),
            updater.$isScanningHomebrew.eraseToAnyPublisher(),
            updater.$isScanningCLITools.eraseToAnyPublisher(),
            privacy.$isScanning.eraseToAnyPublisher(),
            organizer.$isScanning.eraseToAnyPublisher(),
            organizer.$isPlanningAI.eraseToAnyPublisher(),
            extensions.$isScanning.eraseToAnyPublisher(),
            loginItems.$isScanning.eraseToAnyPublisher()
        ])
        .sink { [weak self] _ in self?.objectWillChange.send() }
        .store(in: &cancellables)

        history.objectWillChange
            .debounce(for: .milliseconds(350), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshDiskUsage()
                Task { await self.refreshLiveTrashSize() }
            }
            .store(in: &cancellables)

        mountObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didMountNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self else { return }
            guard let url = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            Task { @MainActor in
                await self.health.refreshNow(rescanDisks: true)
                guard self.settings.externalDrivePrompt else { return }
                if let info = FileSafety.volumeInfo(for: url), info.isExternal || info.isRemovable {
                    self.drivePrompt = info
                }
            }
        }

        unmountObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didUnmountNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.disk.refreshDrives()
                if self.disk.mode == .external,
                   let volume = self.disk.externalVolume,
                   !FileManager.default.fileExists(atPath: volume.url.path) {
                    self.disk.mode = .cleanup
                    self.disk.externalVolume = nil
                    self.disk.extraRoots = []
                    self.disk.report = nil
                    self.disk.selectedIDs = []
                }
                await self.health.refreshNow(rescanDisks: true)
            }
        }

        menuBar.attach(app: self)
        if settings.healthMonitoring { health.startMonitoring() }
        syncTrashWatcher()
        startTrashRefreshLoop()
        refreshLoginItemStatus()
        if settings.autoCheckUpdates {
            Task { await autoCheckForUpdates() }
        }
        if settings.autoCheckAppUpdates {
            Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await updater.autoCheckIfNeeded()
            }
        }
    }

    deinit {
        if let mountObserver { NSWorkspace.shared.notificationCenter.removeObserver(mountObserver) }
        if let unmountObserver { NSWorkspace.shared.notificationCenter.removeObserver(unmountObserver) }
        trashWatcher.stop()
        trashTask?.cancel()
    }

    func syncTrashWatcher() {
        guard settings.trashWatcherEnabled, ProcessInfo.processInfo.environment["PURR_HOME"] == nil else {
            trashWatcher.stop()
            return
        }
        let ignoreStore = ignoreList
        trashWatcher.start(
            trashURL: AppPaths.trash,
            ignoreListProvider: { ignoreStore.pathsSnapshot },
            onDetect: { [weak self] alert in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.trashedAppPrompt = alert
                    if self.settings.notificationsEnabled {
                        NotificationService.shared.notifyTrashedAppLeftovers(
                            appName: alert.appName,
                            count: alert.associations.count,
                            bytes: alert.totalBytes
                        )
                    }
                }
            }
        )
    }

    // MARK: Navigation

    func applyAppearance() {
        guard let nsApp = NSApp else { return }
        switch settings.appearance {
        case .system: nsApp.appearance = nil
        case .light: nsApp.appearance = NSAppearance(named: .aqua)
        case .dark: nsApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func select(_ module: ModuleID) {
        if module != .uninstaller {
            uninstaller.showLeftovers = false
            uninstaller.showReview = false
        }
        if module != .updater { updater.showReview = false }
        if module != .health { health.showFreeMemory = false }
        selectedModule = module
        searchText = ""
        if module == .health, health.snapshot == nil {
            Task { await health.refreshNow() }
        }
    }

    private func mainAppWindow() -> NSWindow? {
        let candidates = NSApp.windows.filter { window in
            guard window.canBecomeMain, !(window is NSPanel) else { return false }
            let id = window.identifier?.rawValue ?? ""
            if id.contains("Settings") || id.contains("Preferences") || id.contains("com_apple_SwiftUI_Settings") { return false }
            if window.title == "Settings" || window.title == "Instellingen" || window.title == "Preferences" { return false }
            return true
        }
        return candidates.first { ($0.identifier?.rawValue ?? "").contains("main") } ?? candidates.first
    }

    var isMainWindowKey: Bool {
        guard let key = NSApp.keyWindow, let main = mainAppWindow() else { return false }
        return key === main && main.attachedSheet == nil && key.sheetParent == nil
    }

    var isMainSheetKey: Bool {
        guard let key = NSApp.keyWindow, let main = mainAppWindow() else { return false }
        return key.sheetParent === main
    }

    func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let window = mainAppWindow() {
            window.makeKeyAndOrderFront(nil)
            return
        }
        openMainWindowHandler?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            self.mainAppWindow()?.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - Unified Read-Only AI Helper

    func openAIHelperForCurrentModule() {
        let ctx = AIHelperContextBuilder.buildModuleContext(app: self, module: selectedModule)
        aiHelper.present(context: ctx)
    }

    func explainItemWithAI(_ item: ScanItem, module: ModuleID? = nil) {
        let ctx = AIHelperContextBuilder.buildScanItemContext(item, module: module ?? selectedModule)
        aiHelper.present(context: ctx)
    }

    func explainLoginItemWithAI(_ record: LoginRecord) {
        aiHelper.present(context: AIHelperContextBuilder.buildLoginItemContext(record))
    }

    func explainExtensionWithAI(_ record: ExtensionRecord) {
        aiHelper.present(context: AIHelperContextBuilder.buildExtensionContext(record))
    }

    func explainAppWithAI(_ record: AppRecord) {
        aiHelper.present(context: AIHelperContextBuilder.buildAppRecordContext(record))
    }

    func explainSecurityCheckWithAI(_ check: SecurityCheck) {
        aiHelper.present(context: AIHelperContextBuilder.buildSecurityCheckContext(check))
    }

    func explainListenerWithAI(_ socket: NetworkSocket) {
        aiHelper.present(context: AIHelperContextBuilder.buildListenerContext(socket))
    }

    func explainOptimizeCheckWithAI(_ check: OptimizeCheck) {
        aiHelper.present(context: AIHelperContextBuilder.buildOptimizeCheckContext(check))
    }

    func explainOptimizeTaskWithAI(_ task: OptimizeSystemTask) {
        aiHelper.present(context: AIHelperContextBuilder.buildOptimizeTaskContext(task))
    }

    func explainAppUpdateWithAI(_ record: AppUpdateRecord) {
        aiHelper.present(context: AIHelperContextBuilder.buildAppUpdateContext(record))
    }

    func explainDiskMapNodeWithAI(_ node: DiskMapNode) {
        aiHelper.present(context: AIHelperContextBuilder.buildDiskMapNodeContext(node))
    }

    func explainOrganizerOperationWithAI(_ op: OrganizerOperation) {
        aiHelper.present(context: AIHelperContextBuilder.buildOrganizerOperationContext(op))
    }

    func focusSearch() {
        searchFocusRequest = UUID()
    }

    func scanCurrentOrAll() {
        if selectedModule == .overview {
            startGlobalScan()
            return
        }
        switch selectedModule {
        case .disk: disk.startScan()
        case .optimize: optimize.startScan()
        case .maintenance: maintenance.startScan()
        case .uninstaller: uninstaller.startScan()
        case .updater:
            if updater.mode == .homebrew {
                updater.startHomebrewScan()
            } else if updater.mode == .cliTools {
                updater.startCLIToolsScan()
            } else {
                updater.startScan()
            }
        case .privacy: privacy.startScan()
        case .extensions: extensions.startScan()
        case .loginItems: loginItems.startScan()
        case .health: Task { await health.refreshNow(rescanDisks: true) }
        case .power: Task { await power.refresh() }
        case .security: Task { await security.refresh() }
        case .organizer:
            if organizer.selectedRoot != nil { organizer.startScan() }
            else { organizer.toast(L("Choose a folder to scan and organize.")) }
        case .permanentDelete: permanentDelete.toast(L("Permanent Delete has no scan. Add files to review them."))
        case .overview: startGlobalScan()
        }
    }

    func cancelCurrentScan() {
        if isGlobalScanning { cancelGlobalScan(); return }
        var cancelledSelected = false
        switch selectedModule {
        case .disk: if disk.isScanning { disk.cancel(); cancelledSelected = true }
        case .optimize: if optimize.isScanning { optimize.cancel(); cancelledSelected = true }
        case .maintenance: if maintenance.isScanning { maintenance.cancel(); cancelledSelected = true }
        case .uninstaller:
            if uninstaller.isScanning { uninstaller.cancel(); cancelledSelected = true }
            if uninstaller.isScanningLeftovers { uninstaller.cancelLeftoverScan(); cancelledSelected = true }
        case .updater:
            if updater.isScanning { updater.cancel(); cancelledSelected = true }
            if updater.isScanningHomebrew { updater.cancelHomebrewScan(); cancelledSelected = true }
            if updater.isScanningCLITools { updater.cancelCLIToolsScan(); cancelledSelected = true }
        case .privacy: if privacy.isScanning { privacy.cancel(); cancelledSelected = true }
        case .extensions: if extensions.isScanning { extensions.cancel(); cancelledSelected = true }
        case .loginItems: if loginItems.isScanning { loginItems.cancel(); cancelledSelected = true }
        case .security: if security.isReading { security.cancelRefresh(); cancelledSelected = true }
        case .organizer: if organizer.isScanning || organizer.isPlanningAI { organizer.cancel(); cancelledSelected = true }
        default: break
        }
        // The Security check-up can also be started from Overview's automatic
        // status read, so Stop Scan should never leave it running.
        if security.isReading { security.cancelRefresh(); cancelledSelected = true }
        // If another non-selected module is scanning, cancel all active scans
        // so Stop Scan (⌘.) is never a silent no-op while enabled.
        if !cancelledSelected && isAnyModuleScanning {
            if disk.isScanning { disk.cancel() }
            if optimize.isScanning { optimize.cancel() }
            if maintenance.isScanning { maintenance.cancel() }
            if uninstaller.isScanning { uninstaller.cancel() }
            if uninstaller.isScanningLeftovers { uninstaller.cancelLeftoverScan() }
            if updater.isScanning { updater.cancel() }
            if updater.isScanningHomebrew { updater.cancelHomebrewScan() }
            if updater.isScanningCLITools { updater.cancelCLIToolsScan() }
            if privacy.isScanning { privacy.cancel() }
            if extensions.isScanning { extensions.cancel() }
            if loginItems.isScanning { loginItems.cancel() }
            if organizer.isScanning || organizer.isPlanningAI { organizer.cancel() }
        }
    }

    // MARK: Global scan

    var isAnyModuleScanning: Bool {
        disk.isScanning || optimize.isScanning || maintenance.isScanning || uninstaller.isScanning || updater.isScanning || updater.isScanningHomebrew || updater.isScanningCLITools || privacy.isScanning || extensions.isScanning || loginItems.isScanning || security.isReading || organizer.isScanning || organizer.isPlanningAI
    }

    func startGlobalScan() {
        guard !isGlobalScanning else { return }
        isGlobalScanning = true
        globalProgress = 0
        globalPhase = L("Getting things ready…")
        disk.switchToCleanup()
        maintenance.startScan()
        uninstaller.startScan()
        let includeUpdater = settings.appUpdatesInGlobalScan
        if includeUpdater { updater.startScan() }
        privacy.startScan()
        extensions.startScan()
        loginItems.startScan()
        security.beginRefresh()
        Task { await power.refresh() }
        Task { await health.refreshNow() }
        globalTask?.cancel()
        globalTask = Task {
            var startedOptimize = false
            while isAnyModuleScanning || !startedOptimize {
                if Task.isCancelled { break }
                // Wait for disk, maintenance and user LaunchAgents before starting
                // Optimize so it reuses their already-scanned results instead of
                // traversing caches, logs and LaunchAgents twice.
                if !startedOptimize && !disk.isScanning && !maintenance.isScanning && (!loginItems.isScanning || !loginItems.manageable.isEmpty) {
                    startedOptimize = true
                    let reuse = OptimizeScanReuse(
                        diskReport: disk.cleanupReport,
                        invalidAgents: maintenance.invalidAgents,
                        userLaunchAgents: loginItems.manageable
                    )
                    optimize.startScan(reusing: reuse)
                }
                let phases = [disk.isScanning ? disk.phase : "", optimize.isScanning ? optimize.phase : "", maintenance.isScanning ? maintenance.phase : "", uninstaller.isScanning ? uninstaller.phase : "", updater.isScanning ? updater.phase : "", updater.isScanningHomebrew ? updater.homebrewPhase : "", updater.isScanningCLITools ? updater.cliToolsPhase : "", privacy.isScanning ? privacy.phase : "", extensions.isScanning ? extensions.phase : "", loginItems.isScanning ? loginItems.phase : "", security.isReading ? security.phase : ""].filter { !$0.isEmpty }
                var values: [Double] = [
                    disk.isScanning ? disk.progress : 1,
                    startedOptimize ? (optimize.isScanning ? optimize.progress : 1) : 0,
                    maintenance.isScanning ? maintenance.progress : 1,
                    uninstaller.isScanning ? uninstaller.progress : 1,
                    privacy.isScanning ? privacy.progress : 1,
                    extensions.isScanning ? extensions.progress : 1,
                    loginItems.isScanning ? loginItems.progress : 1,
                    security.isReading ? security.progress : 1
                ]
                if includeUpdater || updater.isScanning {
                    values.append(updater.isScanning ? updater.progress : 1)
                }
                if includeUpdater || updater.isScanningHomebrew {
                    values.append(updater.isScanningHomebrew ? updater.homebrewProgress : 1)
                }
                if includeUpdater || updater.isScanningCLITools {
                    values.append(updater.isScanningCLITools ? updater.cliToolsProgress : 1)
                }
                globalProgress = values.reduce(0, +) / Double(max(1, values.count))
                if let current = phases.first { globalPhase = current }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            // cancelGlobalScan already reset the state; don't report completion.
            if Task.isCancelled { return }
            globalProgress = 1
            globalPhase = L("Scan complete")
            isGlobalScanning = false
            lastGlobalScan = Date()
            settings.lastScan = Date()
            hasScannedThisSession = true
            await refreshLiveTrashSize()
            if settings.notificationsEnabled {
                if settings.cleanupReminders {
                    NotificationService.shared.notifyScanComplete(bytes: estimatedRemovableBytes)
                }
                // Continuous thresholds are evaluated by the Mac Health monitor,
                // so a scan does not duplicate a memory, CPU, Trash or disk alert.
            }
            if let volume = FileSafety.rootVolume() { diskUsage = volume }
        }
    }

    func cancelGlobalScan() {
        disk.cancel()
        optimize.cancel()
        maintenance.cancel()
        uninstaller.cancel()
        updater.cancel()
        updater.cancelHomebrewScan()
        updater.cancelCLIToolsScan()
        privacy.cancel()
        extensions.cancel()
        loginItems.cancel()
        security.cancelRefresh()
        globalTask?.cancel()
        isGlobalScanning = false
        globalProgress = 0
        globalPhase = L("Scan cancelled")
        toast(L("Scan cancelled"))
    }

    // MARK: Overview metrics

    nonisolated static func deduplicateRemovableItems(_ items: [ScanItem]) -> [ScanItem] {
        var kept: [(canonical: String, item: ScanItem)] = []
        let ordered = items
            .map { (canonical: FileSafety.canonicalPathPreservingLastComponent($0.url.standardizedFileURL.path), item: $0) }
            .sorted { $0.canonical.count < $1.canonical.count }
        for entry in ordered {
            if kept.contains(where: { FileSafety.isInsideCaseInsensitive(entry.canonical, root: $0.canonical) }) {
                continue
            }
            kept.append(entry)
        }
        return kept.map(\.item)
    }

    private var deduplicatedRemovableItems: [ScanItem] {
        let diskItems = disk.cleanupItems.filter { !$0.isInformational && !$0.isProtected && $0.category != .trash }
        let maintItems = maintenance.items.filter { !$0.isInformational && !$0.isProtected && !$0.isDeepScanCandidate }
        let privacyItems = privacy.items.filter { !$0.isInformational && !$0.isProtected && $0.category != .recentItems }
        return Self.deduplicateRemovableItems(diskItems + maintItems + privacyItems)
    }

    var estimatedRemovableBytes: Int64 {
        deduplicatedRemovableItems.reduce(0) { $0 + $1.size }
    }

    var estimatedRemovableCount: Int {
        deduplicatedRemovableItems.count
    }

    var bytesMovedToTrash: Int64 {
        history.events.filter { event in
            [ModuleID.disk, .optimize, .maintenance, .uninstaller, .privacy].contains(event.module) && event.movedToTrash != false
        }.reduce(0) { $0 + $1.bytes }
    }

    var lastScanDate: Date? {
        let dates = [disk.lastScan, optimize.lastScan, maintenance.lastScan, uninstaller.lastScan, updater.lastScan, privacy.lastScan, extensions.lastScan, loginItems.lastScan, lastGlobalScan, settings.lastScan].compactMap { $0 }
        return dates.max()
    }

    var summaries: [ModuleSummary] {
        [
            ModuleSummary(id: .disk, bytes: disk.cleanupEstimatedBytes, itemCount: disk.cleanupRemovableCount, lastScan: disk.cleanupReport?.scannedAt ?? disk.lastScan, note: disk.cleanupReport == nil ? L("No scan results yet.") : disk.cleanupReport?.coverageNote),
            ModuleSummary(id: .optimize, bytes: optimize.snapshot?.reclaimableBytes ?? 0, itemCount: optimize.snapshot?.attentionCount ?? 0, lastScan: optimize.lastScan, note: optimize.snapshot.map { $0.attentionCount == 0 ? L("All clear") : ($0.attentionCount == 1 ? L("1 check needs attention") : L("%d checks need attention", $0.attentionCount)) } ?? L("No scan results yet.")),
            ModuleSummary(id: .maintenance, bytes: maintenance.estimatedBytes, itemCount: maintenance.findingCount, lastScan: maintenance.lastScan, note: maintenance.report == nil ? L("No scan results yet.") : maintenance.report?.coverageNote),
            ModuleSummary(id: .uninstaller, bytes: uninstaller.apps.reduce(0) { $0 + $1.size }, itemCount: uninstaller.apps.count, lastScan: uninstaller.lastScan, note: uninstaller.lastScan == nil ? L("No scan results yet.") : (uninstaller.apps.isEmpty ? L("No apps were found") : nil)),
            ModuleSummary(
                id: .updater,
                bytes: 0,
                itemCount: updater.totalActionableUpdatesCount,
                lastScan: updater.latestAnyUpdateScan,
                note: updater.updatesBreakdownNote
            ),
            ModuleSummary(id: .privacy, bytes: privacy.items.filter { !$0.isInformational && !$0.isProtected }.reduce(0) { $0 + $1.size }, itemCount: privacy.items.filter { $0.category != .recentItems && !$0.isInformational && !$0.isProtected }.count, lastScan: privacy.lastScan, note: privacy.report == nil ? L("No scan results yet.") : privacy.report?.coverageNote),
            ModuleSummary(id: .health, bytes: 0, itemCount: health.activeAlerts.count, lastScan: health.snapshot?.readAt, note: health.snapshot == nil ? L("Reading this Mac…") : (health.activeAlerts.isEmpty ? L("All clear") : health.statusHeadline)),
            ModuleSummary(id: .extensions, bytes: 0, itemCount: extensions.records.count, lastScan: extensions.lastScan, note: extensions.lastScan == nil ? L("No scan results yet.") : nil),
            ModuleSummary(id: .loginItems, bytes: 0, itemCount: loginItems.records.count, lastScan: loginItems.lastScan, note: loginItems.isScanning ? L("Scanning…") : (loginItems.lastScan == nil ? L("No scan results yet.") : (loginItems.readableBackgroundItems ? nil : L("Partial scan")))),
            ModuleSummary(id: .security, bytes: 0, itemCount: security.snapshot?.attentionCount ?? 0, lastScan: security.snapshot?.readAt, note: security.isReading ? L("Checking…") : (security.snapshot?.checkupSummary ?? L("Not checked yet"))),
            ModuleSummary(id: .power, bytes: 0, itemCount: power.snapshot?.settings.count ?? 0, lastScan: power.snapshot?.readAt, note: power.snapshot == nil ? L("Read-only") : nil),
            ModuleSummary(
                id: .organizer,
                bytes: organizer.plan?.totalBytes ?? 0,
                itemCount: organizer.plan?.operations.count ?? 0,
                lastScan: organizer.snapshot?.scannedAt,
                note: organizer.plan.map { $0.operations.isEmpty ? L("All tidy") : $0.sourceLabel }
                    ?? (organizer.undoableBatchesCount > 0 ? L("%d undoable batches", organizer.undoableBatchesCount) : L("Offline rules & opt-in AI"))
            ),
            ModuleSummary(id: .permanentDelete, bytes: permanentDelete.totalBytes, itemCount: permanentDelete.items.count, lastScan: nil, note: permanentDelete.items.isEmpty ? L("A separate, deliberate erase.") : nil),
        ]
    }

    func summary(for module: ModuleID) -> ModuleSummary {
        summaries.first { $0.id == module } ?? ModuleSummary(id: module, bytes: 0, itemCount: 0, lastScan: nil, note: nil)
    }

    func refreshLiveTrashSize() async {
        let request = UUID()
        latestTrashRequest = request
        let measured: Int64? = await Task.detached(priority: .utility) {
            let result = FileSafety.directorySize(AppPaths.trash)
            return result.complete ? result.size : nil
        }.value
        guard request == latestTrashRequest else { return }
        trashBytesLive = measured
        health.trashBytes = measured
    }

    private func startTrashRefreshLoop() {
        trashTask?.cancel()
        trashTask = Task { [weak self] in
            await self?.refreshLiveTrashSize()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 120_000_000_000)
                if Task.isCancelled { break }
                await self?.refreshLiveTrashSize()
            }
        }
    }

    // MARK: - Menu bar / login item

    func setBackgroundMode(_ enabled: Bool) {
        settings.backgroundMode = enabled
        if enabled && !settings.menuBarEnabled {
            settings.menuBarEnabled = true
        }
        menuBar.sync()
    }

    func setOpenAtLogin(_ enabled: Bool) {
        do {
            try LoginItemManager.setEnabled(enabled)
            settings.openAtLogin = enabled
            refreshLoginItemStatus(clearError: true)
            toast(LoginItemManager.statusText)
        } catch {
            settings.openAtLogin = LoginItemManager.isEnabled
            loginItemError = error.localizedDescription
            refreshLoginItemStatus(clearError: false)
            toast(L("The login item could not be changed. %@", error.localizedDescription))
        }
    }

    func refreshLoginItemStatus(clearError: Bool = true) {
        let status = LoginItemManager.status
        switch status {
        case .enabled:
            settings.openAtLogin = true
            if clearError { loginItemError = nil }
        case .notRegistered, .notFound:
            settings.openAtLogin = false
            if clearError { loginItemError = nil }
        case .requiresApproval:
            settings.openAtLogin = true
            if clearError { loginItemError = nil }
        @unknown default:
            break
        }
        loginItemStatus = LoginItemManager.statusText
    }

    func openLoginItemsSettings() {
        LoginItemManager.openLoginItemsSettings()
    }

    func refreshDiskUsage() {
        diskUsage = FileSafety.rootVolume()
    }

    // MARK: Notifications

    func updateNotificationSchedule(requestAuthorization: Bool) async {
        if requestAuthorization {
            let granted = await NotificationService.shared.requestAuthorization()
            settings.notificationsEnabled = granted
            if !granted { toast(L("Notifications are off until you allow them.")) }
        }
        NotificationService.shared.scheduleReminders(
            cleanup: settings.cleanupReminders,
            trash: settings.trashReminder,
            intervalDays: settings.reminderIntervalDays,
            trashThresholdMB: settings.trashThresholdMB
        )
    }

    // MARK: Updates

    var shouldShowUpdateBanner: Bool {
        guard !isUpdateBannerDismissed else { return false }
        switch updateState {
        case .available, .downloading, .readyToInstall, .installing:
            return true
        case .failed(_, let feed):
            return feed != nil
        default:
            return false
        }
    }

    func autoCheckForUpdates() async {
        // Deterministic test and screenshot runs opt out through the same
        // environment that isolates their defaults and scan fixtures.
        guard ProcessInfo.processInfo.environment["PURR_DISABLE_UPDATE_CHECKS"] != "1" else { return }
        guard UpdateChecker.shouldAutoCheck(
            isEnabled: settings.autoCheckUpdates,
            feedURL: settings.feedURL,
            publicKeyBase64: settings.publicKey,
            alreadyCheckedThisLaunch: didAutoCheckForUpdatesThisLaunch
        ) else { return }
        didAutoCheckForUpdatesThisLaunch = true
        await checkForUpdates(manual: false)
    }

    func checkForUpdates(manual: Bool) async {
        guard !updateState.isBusy else {
            if manual { toast(L("An update check or download is already in progress.")) }
            return
        }
        cancelUpdateDownload(cleanupState: false)
        if case .readyToInstall(let staged) = updateState {
            SelfUpdater.cleanupStage(staged)
        }
        updateState = .checking
        let result = await UpdateChecker.check(feedURL: settings.feedURL, publicKeyBase64: settings.publicKey)
        switch result {
        case .notConfigured:
            updateState = .notConfigured
            if manual { toast(L("No signed release feed is configured. Add a feed URL and its Ed25519 public key to enable update checks.")) }
        case .upToDate(let version):
            settings.lastUpdateCheck = Date()
            updateState = .upToDate(version)
            if manual { toast(L("You are up to date.")) }
        case .available(let feed):
            settings.lastUpdateCheck = Date()
            updateState = .available(feed)
            isUpdateBannerDismissed = false
            toast(L("A newer version is available.") + " \(feed.version)")
        case .invalidSignature:
            let message = L("The update feed could not be verified.")
            updateState = .failed(message)
            if manual { toast(message) }
        case .unreachable(let reason):
            let message = L("The update feed could not be reached.") + " " + reason
            updateState = .failed(message)
            if manual { toast(message) }
        case .invalidFeed:
            let message = L("The update feed could not be verified.")
            updateState = .failed(message)
            if manual { toast(message) }
        }
    }

    func startUpdateDownload(_ feed: UpdateFeed, installWhenReady: Bool = false) {
        let writable = SelfUpdater.canInstallInPlace()
        guard writable.allowed else {
            toast(writable.reason ?? L("Cannot update in place."))
            return
        }
        guard SelfUpdater.canDownloadInApp(feed) else {
            if let url = URL(string: feed.url) { SystemActions.open(url) }
            return
        }
        cancelUpdateDownload(cleanupState: false)
        if case .readyToInstall(let previous) = updateState {
            SelfUpdater.cleanupStage(previous)
        }
        let token = UUID()
        updateToken = token
        let flag = CancelFlag()
        updateCancelFlag = flag
        isUpdateBannerDismissed = false
        updateState = .downloading(feed, progress: 0.02, status: L("Downloading Purr %@…", feed.version))
        let progress: @Sendable (Double, String) -> Void = { [weak self] fraction, status in
            Task { @MainActor in
                guard let self, self.updateToken == token, case .downloading = self.updateState else { return }
                self.updateState = .downloading(feed, progress: fraction, status: status)
            }
        }
        updateTask = Task { [weak self] in
            do {
                let staged = try await SelfUpdater.stageUpdate(feed: feed, cancelled: { flag.isCancelled }, progress: progress)
                guard let self, self.updateToken == token, !Task.isCancelled, !flag.isCancelled else {
                    SelfUpdater.cleanupStage(staged)
                    return
                }
                self.updateState = .readyToInstall(staged)
                if installWhenReady {
                    self.installStagedUpdate(staged)
                }
            } catch let error as SelfUpdateError {
                guard let self, self.updateToken == token else { return }
                if error == .cancelled || flag.isCancelled {
                    self.updateState = .available(feed)
                } else {
                    self.updateState = .failed(error.localizedDescription, feed: feed)
                    self.toast(error.localizedDescription)
                }
            } catch {
                guard let self, self.updateToken == token else { return }
                if Task.isCancelled || flag.isCancelled {
                    self.updateState = .available(feed)
                } else {
                    let message = L("The update could not be downloaded.") + " " + error.localizedDescription
                    self.updateState = .failed(message, feed: feed)
                    self.toast(message)
                }
            }
        }
    }

    func dismissUpdateBanner() {
        isUpdateBannerDismissed = true
    }

    func cancelUpdateDownload(cleanupState: Bool = true) {
        let currentFeed = updateState.feed
        updateToken = UUID()
        updateCancelFlag.cancel()
        updateTask?.cancel()
        updateTask = nil
        if cleanupState {
            if case .readyToInstall(let staged) = updateState {
                SelfUpdater.cleanupStage(staged)
            }
            if let currentFeed {
                updateState = .available(currentFeed)
            }
        }
    }

    func installStagedUpdate(_ staged: StagedUpdate) {
        updateState = .installing(staged.feed)
        do {
            _ = try SelfUpdater.launchInstaller(staged: staged)
            // Stop monitoring cleanly and quit so the helper swaps the bundle and relaunches.
            health.stopMonitoring()
            NSApp.terminate(nil)
        } catch let error as SelfUpdateError {
            SelfUpdater.cleanupStage(staged)
            updateState = .failed(error.localizedDescription, feed: staged.feed)
            toast(error.localizedDescription)
        } catch {
            SelfUpdater.cleanupStage(staged)
            let message = L("Could not start the update helper.") + " " + error.localizedDescription
            updateState = .failed(message, feed: staged.feed)
            toast(message)
        }
    }

    // MARK: Ignore list

    func ignore(_ item: ScanItem) {
        ignoreList.add(item.url)
        disk.removeFromReport(item)
        disk.pruneIgnoredItem(item)
        optimize.removeFromReport(item)
        maintenance.removeFromReport(item)
        maintenance.persistCache()
        privacy.removeFromReport(item)
        uninstaller.removeFromLeftovers(item)
        uninstaller.removeAssociation(item)
        toast(L("Add to Ignore List") + ": " + item.name)
    }

    func clearAllScanCaches() {
        ScanCacheStore.shared.clearAll()
        disk.clearCachedResults()
        maintenance.clearCachedResults()
        privacy.clearCachedResults()
        uninstaller.clearCachedResults()
        updater.clearCachedResults()
        extensions.clearCachedResults()
        loginItems.clearCachedResults()
    }

    // MARK: Toast

    func toast(_ message: String) {
        toast = ToastMessage(text: message)
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if !Task.isCancelled { self.toast = nil }
        }
    }
}

extension BaseScanModel {
    func removeFromReport(_ item: ScanItem) {
        guard var current = report else { return }
        let root = FileSafety.canonicalPathPreservingLastComponent(item.url.standardizedFileURL.path)
        let removedIDs = Set(current.items.filter { candidate in
            candidate.id == item.id || FileSafety.isInside(FileSafety.canonicalPathPreservingLastComponent(candidate.url.standardizedFileURL.path), root: root)
        }.map(\.id))
        current.items.removeAll { removedIDs.contains($0.id) }
        report = current
        selectedIDs.subtract(removedIDs)
    }
}
