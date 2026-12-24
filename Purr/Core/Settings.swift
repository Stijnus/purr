import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case system, english, dutch

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return L("Follow System Language")
        case .english: return L("English")
        case .dutch: return L("Dutch")
        }
    }
}

enum AppearanceMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return L("System default")
        case .light: return L("Light")
        case .dark: return L("Dark")
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum MenuBarMetric: String, CaseIterable, Identifiable, Codable, Sendable {
    case cpu, memory, gpu, disk, network, battery

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: return L("CPU")
        case .memory: return L("Memory")
        case .gpu: return L("GPU")
        case .disk: return L("Disk free")
        case .network: return L("Network")
        case .battery: return L("Battery")
        }
    }

    var symbol: String {
        switch self {
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .gpu: return "square.3.layers.3d"
        case .disk: return "internaldrive"
        case .network: return "network"
        case .battery: return "battery.75"
        }
    }
}

/// Small, observable preferences store. Values are kept in UserDefaults and never
/// sent anywhere. The ignore list and history live in separate JSON files.
@MainActor
final class AppSettings: ObservableObject {
    private static let bundledFeedURL = (Bundle.main.object(forInfoDictionaryKey: "PurrFeedURL") as? String) ?? ""
    private static let bundledPublicKey = (Bundle.main.object(forInfoDictionaryKey: "PurrFeedPublicKey") as? String) ?? ""

    /// Earlier Fettle builds used the same defaults domain but wrote `fettle.*`
    /// keys. Copy those values to the `purr.*` keys; existing Purr values win.
    nonisolated static func migrateLegacyDefaults(in values: [String: Any]) -> [String: Any] {
        let legacyPrefix = "fettle."
        let currentPrefix = "purr."
        var migrated = values
        for (key, value) in values where key.hasPrefix(legacyPrefix) {
            let currentKey = currentPrefix + String(key.dropFirst(legacyPrefix.count))
            if migrated[currentKey] == nil {
                migrated[currentKey] = value
            }
        }
        return migrated
    }

    nonisolated static func migrateLegacyDefaultsIfNeeded(_ defaults: UserDefaults) {
        let original = defaults.dictionaryRepresentation()
        let migrated = migrateLegacyDefaults(in: original)
        for (key, value) in migrated where original[key] == nil {
            defaults.set(value, forKey: key)
        }
    }

    private final class DefaultsBox {
        private let userDefaults: UserDefaults?
        private var memory: [String: Any]

        init(seed: [String: Any]? = nil) {
            self.memory = seed ?? [:]
            if seed != nil {
                self.userDefaults = nil
                return
            }
            if let suite = ProcessInfo.processInfo.environment["PURR_DEFAULTS_SUITE"], !suite.isEmpty {
                if suite == "memory" {
                    self.userDefaults = nil
                } else {
                    let defaults = UserDefaults(suiteName: suite) ?? .standard
                    AppSettings.migrateLegacyDefaultsIfNeeded(defaults)
                    self.userDefaults = defaults
                }
            } else {
                let defaults = UserDefaults.standard
                AppSettings.migrateLegacyDefaultsIfNeeded(defaults)
                self.userDefaults = defaults
            }
        }

        func object(forKey key: String) -> Any? {
            userDefaults != nil ? userDefaults?.object(forKey: key) : memory[key]
        }

        func string(forKey key: String) -> String? {
            userDefaults != nil ? userDefaults?.string(forKey: key) : (memory[key] as? String)
        }

        func stringArray(forKey key: String) -> [String]? {
            userDefaults != nil ? userDefaults?.stringArray(forKey: key) : (memory[key] as? [String])
        }

        func stringDictionary(forKey key: String) -> [String: String]? {
            userDefaults != nil ? (userDefaults?.dictionary(forKey: key) as? [String: String]) : (memory[key] as? [String: String])
        }

        func set(_ value: Any?, forKey key: String) {
            if let userDefaults {
                userDefaults.set(value, forKey: key)
            } else if let value {
                memory[key] = value
            } else {
                memory.removeValue(forKey: key)
            }
        }
    }

    private let defaults: DefaultsBox

    @Published var language: AppLanguage { didSet { defaults.set(language.rawValue, forKey: Keys.language); L10n.apply(language: language); objectWillChange.send() } }
    @Published var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) } }
    @Published var cleanupReminders: Bool { didSet { defaults.set(cleanupReminders, forKey: Keys.cleanupReminders) } }
    @Published var trashReminder: Bool { didSet { defaults.set(trashReminder, forKey: Keys.trashReminder) } }
    @Published var trashThresholdMB: Int { didSet { defaults.set(trashThresholdMB, forKey: Keys.trashThresholdMB) } }
    @Published var reminderIntervalDays: Int { didSet { defaults.set(reminderIntervalDays, forKey: Keys.reminderInterval) } }
    @Published var diskSpaceAlert: Bool { didSet { defaults.set(diskSpaceAlert, forKey: Keys.diskSpaceAlert) } }
    /// 0 selects the automatic threshold: the
    /// option nearest to 10% of disk size.
    @Published var diskSpaceThresholdGB: Int { didSet { defaults.set(diskSpaceThresholdGB, forKey: Keys.diskSpaceThresholdGB) } }
    @Published var notificationsEnabled: Bool { didSet { defaults.set(notificationsEnabled, forKey: Keys.notificationsEnabled) } }
    @Published var soundEnabled: Bool { didSet { defaults.set(soundEnabled, forKey: Keys.soundEnabled) } }
    @Published var soundName: String { didSet { defaults.set(soundName, forKey: Keys.soundName) } }
    @Published var externalDrivePrompt: Bool { didSet { defaults.set(externalDrivePrompt, forKey: Keys.externalDrivePrompt) } }
    @Published var autoCheckUpdates: Bool { didSet { defaults.set(autoCheckUpdates, forKey: Keys.autoCheckUpdates) } }
    @Published var feedURL: String { didSet { defaults.set(feedURL, forKey: Keys.feedURL) } }
    @Published var publicKey: String { didSet { defaults.set(publicKey, forKey: Keys.publicKey) } }
    @Published var largeFileThresholdMB: Int { didSet { defaults.set(largeFileThresholdMB, forKey: Keys.largeFileThreshold) } }
    @Published var extraAppFolders: [String] { didSet { defaults.set(extraAppFolders, forKey: Keys.extraAppFolders) } }
    @Published var lastUpdateCheck: Date? { didSet { defaults.set(lastUpdateCheck, forKey: Keys.lastUpdateCheck) } }
    @Published var lastAppUpdateCheck: Date? { didSet { defaults.set(lastAppUpdateCheck, forKey: Keys.lastAppUpdateCheck) } }
    @Published var autoCheckAppUpdates: Bool { didSet { defaults.set(autoCheckAppUpdates, forKey: Keys.autoCheckAppUpdates) } }
    @Published var appUpdatesInGlobalScan: Bool { didSet { defaults.set(appUpdatesInGlobalScan, forKey: Keys.appUpdatesInGlobalScan) } }
    @Published var lastScan: Date? { didSet { defaults.set(lastScan, forKey: Keys.lastScan) } }
    /// Broken personal LaunchAgents are the one cleanup class Purr may apply
    /// without a click: they cannot start, and Trash keeps the file restorable.
    @Published var autoCleanBrokenStartupAgents: Bool { didSet { defaults.set(autoCleanBrokenStartupAgents, forKey: Keys.autoCleanBrokenStartupAgents) } }

    // Mac health and menu bar
    @Published var healthMonitoring: Bool { didSet { defaults.set(healthMonitoring, forKey: Keys.healthMonitoring) } }
    @Published var sampleIntervalSeconds: Int { didSet { defaults.set(sampleIntervalSeconds, forKey: Keys.sampleIntervalSeconds) } }
    @Published var activityHistoryEnabled: Bool { didSet { defaults.set(activityHistoryEnabled, forKey: Keys.activityHistoryEnabled) } }
    @Published var menuBarEnabled: Bool { didSet { defaults.set(menuBarEnabled, forKey: Keys.menuBarEnabled) } }
    @Published var menuBarShowsCPU: Bool {
        didSet {
            defaults.set(menuBarShowsCPU, forKey: Keys.menuBarShowsCPU)
            if menuBarShowsCPU && !menuBarMetrics.contains(.cpu) {
                menuBarMetrics.insert(.cpu, at: 0)
            } else if !menuBarShowsCPU && menuBarMetrics.contains(.cpu) {
                menuBarMetrics.removeAll { $0 == .cpu }
            }
        }
    }
    @Published var menuBarMetrics: [MenuBarMetric] {
        didSet {
            defaults.set(menuBarMetrics.map(\.rawValue), forKey: Keys.menuBarMetrics)
            let hasCPU = menuBarMetrics.contains(.cpu)
            if menuBarShowsCPU != hasCPU {
                menuBarShowsCPU = hasCPU
            }
        }
    }
    @Published var backgroundMode: Bool { didSet { defaults.set(backgroundMode, forKey: Keys.backgroundMode) } }
    @Published var openAtLogin: Bool { didSet { defaults.set(openAtLogin, forKey: Keys.openAtLogin) } }
    @Published var memoryPressureAlert: Bool { didSet { defaults.set(memoryPressureAlert, forKey: Keys.memoryPressureAlert) } }
    @Published var highCPUAlert: Bool { didSet { defaults.set(highCPUAlert, forKey: Keys.highCPUAlert) } }
    @Published var highCPUThreshold: Int { didSet { defaults.set(highCPUThreshold, forKey: Keys.highCPUThreshold) } }
    @Published var driveHealthAlert: Bool { didSet { defaults.set(driveHealthAlert, forKey: Keys.driveHealthAlert) } }
    @Published var externalDriveAlert: Bool { didSet { defaults.set(externalDriveAlert, forKey: Keys.externalDriveAlert) } }

    // Trash watcher, updater skipped versions and security preferences
    @Published var trashWatcherEnabled: Bool { didSet { defaults.set(trashWatcherEnabled, forKey: Keys.trashWatcherEnabled) } }
    @Published var skippedAppVersions: [String: String] { didSet { defaults.set(skippedAppVersions, forKey: Keys.skippedAppVersions) } }
    @Published var securityResolveHostnames: Bool { didSet { defaults.set(securityResolveHostnames, forKey: Keys.securityResolveHostnames) } }

    // Opt-in AI Organizer (BYOK / local Ollama — off by default, keys stay in Keychain)
    @Published var aiOrganizerEnabled: Bool { didSet { defaults.set(aiOrganizerEnabled, forKey: Keys.aiOrganizerEnabled) } }
    @Published var aiProviderPreset: AIProviderPreset { didSet { defaults.set(aiProviderPreset.rawValue, forKey: Keys.aiProviderPreset) } }
    @Published var aiBaseURL: String { didSet { defaults.set(aiBaseURL, forKey: Keys.aiBaseURL) } }
    @Published var aiModel: String { didSet { defaults.set(aiModel, forKey: Keys.aiModel) } }
    @Published var aiAllowRenames: Bool { didSet { defaults.set(aiAllowRenames, forKey: Keys.aiAllowRenames) } }
    @Published var aiCustomInstructions: String { didSet { defaults.set(aiCustomInstructions, forKey: Keys.aiCustomInstructions) } }
    /// Monotonic counter bumped whenever an AI Keychain key is saved, deleted or reset so open sheets re-validate immediately.
    @Published var aiKeychainRevision: Int = 0

    func notifyAIKeychainChanged() {
        aiKeychainRevision &+= 1
    }

    private enum Keys {
        static let language = "purr.language"
        static let appearance = "purr.appearance"
        static let cleanupReminders = "purr.cleanupReminders"
        static let trashReminder = "purr.trashReminder"
        static let trashThresholdMB = "purr.trashThresholdMB"
        static let reminderInterval = "purr.reminderInterval"
        static let diskSpaceAlert = "purr.diskSpaceAlert"
        static let diskSpaceThresholdGB = "purr.diskSpaceThresholdGB"
        static let notificationsEnabled = "purr.notificationsEnabled"
        static let soundEnabled = "purr.soundEnabled"
        static let soundName = "purr.soundName"
        static let externalDrivePrompt = "purr.externalDrivePrompt"
        static let autoCheckUpdates = "purr.autoCheckUpdates"
        static let feedURL = "purr.feedURL"
        static let publicKey = "purr.publicKey"
        static let largeFileThreshold = "purr.largeFileThresholdMB"
        static let extraAppFolders = "purr.extraAppFolders"
        static let lastUpdateCheck = "purr.lastUpdateCheck"
        static let lastAppUpdateCheck = "purr.lastAppUpdateCheck"
        static let autoCheckAppUpdates = "purr.autoCheckAppUpdates"
        static let appUpdatesInGlobalScan = "purr.appUpdatesInGlobalScan"
        static let lastScan = "purr.lastScan"
        static let autoCleanBrokenStartupAgents = "purr.autoCleanBrokenStartupAgents"
        static let healthMonitoring = "purr.healthMonitoring"
        static let sampleIntervalSeconds = "purr.sampleIntervalSeconds"
        static let activityHistoryEnabled = "purr.activityHistoryEnabled"
        static let menuBarEnabled = "purr.menuBarEnabled"
        static let menuBarShowsCPU = "purr.menuBarShowsCPU"
        static let menuBarMetrics = "purr.menuBarMetrics"
        static let backgroundMode = "purr.backgroundMode"
        static let openAtLogin = "purr.openAtLogin"
        static let memoryPressureAlert = "purr.memoryPressureAlert"
        static let highCPUAlert = "purr.highCPUAlert"
        static let highCPUThreshold = "purr.highCPUThreshold"
        static let driveHealthAlert = "purr.driveHealthAlert"
        static let externalDriveAlert = "purr.externalDriveAlert"
        static let trashWatcherEnabled = "purr.trashWatcherEnabled"
        static let skippedAppVersions = "purr.skippedAppVersions"
        static let securityResolveHostnames = "purr.securityResolveHostnames"
        static let aiOrganizerEnabled = "purr.aiOrganizerEnabled"
        static let aiProviderPreset = "purr.aiProviderPreset"
        static let aiBaseURL = "purr.aiBaseURL"
        static let aiModel = "purr.aiModel"
        static let aiAllowRenames = "purr.aiAllowRenames"
        static let aiCustomInstructions = "purr.aiCustomInstructions"
    }

    func reset() {
        language = .system
        appearance = .system
        cleanupReminders = false
        trashReminder = false
        trashThresholdMB = Rules.defaultTrashThresholdMB
        reminderIntervalDays = Rules.Reminder.defaultDays
        diskSpaceAlert = false
        diskSpaceThresholdGB = 0
        notificationsEnabled = false
        soundEnabled = true
        soundName = "Glass"
        externalDrivePrompt = false
        autoCheckUpdates = true
        feedURL = Self.bundledFeedURL
        publicKey = Self.bundledPublicKey
        largeFileThresholdMB = 100
        extraAppFolders = []
        lastUpdateCheck = nil
        lastAppUpdateCheck = nil
        autoCheckAppUpdates = false
        appUpdatesInGlobalScan = false
        lastScan = nil
        autoCleanBrokenStartupAgents = true
        healthMonitoring = true
        sampleIntervalSeconds = 3
        activityHistoryEnabled = true
        menuBarEnabled = true
        menuBarShowsCPU = true
        menuBarMetrics = [.cpu]
        backgroundMode = false
        openAtLogin = false
        memoryPressureAlert = true
        highCPUAlert = true
        highCPUThreshold = 85
        driveHealthAlert = true
        externalDriveAlert = false
        trashWatcherEnabled = false
        skippedAppVersions = [:]
        securityResolveHostnames = false
        aiOrganizerEnabled = false
        aiProviderPreset = .deepseek
        aiBaseURL = AIProviderPreset.deepseek.defaultBaseURL
        aiModel = AIProviderPreset.deepseek.defaultModel
        aiAllowRenames = false
        aiCustomInstructions = ""
        AIKeychainStore.clearAllKeys()
        notifyAIKeychainChanged()
    }

    init(memoryDefaults: [String: Any]? = nil) {
        defaults = DefaultsBox(seed: memoryDefaults)
        let forcedLanguage = ProcessInfo.processInfo.environment["PURR_LANG"].flatMap(AppLanguage.init(rawValue:))
        let forcedAppearance = ProcessInfo.processInfo.environment["PURR_APPEARANCE"].flatMap(AppearanceMode.init(rawValue:))
        language = forcedLanguage ?? (AppLanguage(rawValue: defaults.string(forKey: Keys.language) ?? "") ?? .system)
        appearance = forcedAppearance ?? (AppearanceMode(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system)
        cleanupReminders = defaults.object(forKey: Keys.cleanupReminders) as? Bool ?? false
        trashReminder = defaults.object(forKey: Keys.trashReminder) as? Bool ?? false
        trashThresholdMB = defaults.object(forKey: Keys.trashThresholdMB) as? Int ?? Rules.defaultTrashThresholdMB
        reminderIntervalDays = defaults.object(forKey: Keys.reminderInterval) as? Int ?? Rules.Reminder.defaultDays
        diskSpaceAlert = defaults.object(forKey: Keys.diskSpaceAlert) as? Bool ?? false
        diskSpaceThresholdGB = defaults.object(forKey: Keys.diskSpaceThresholdGB) as? Int ?? 0
        notificationsEnabled = defaults.object(forKey: Keys.notificationsEnabled) as? Bool ?? false
        soundEnabled = defaults.object(forKey: Keys.soundEnabled) as? Bool ?? true
        soundName = defaults.string(forKey: Keys.soundName) ?? "Glass"
        externalDrivePrompt = defaults.object(forKey: Keys.externalDrivePrompt) as? Bool ?? false
        // Check Purr's signed feed once on every launch by default. An explicit
        // opt-out stored by an earlier build still wins.
        autoCheckUpdates = defaults.object(forKey: Keys.autoCheckUpdates) as? Bool ?? true
        feedURL = defaults.string(forKey: Keys.feedURL) ?? Self.bundledFeedURL
        publicKey = defaults.string(forKey: Keys.publicKey) ?? Self.bundledPublicKey
        largeFileThresholdMB = defaults.object(forKey: Keys.largeFileThreshold) as? Int ?? 100
        extraAppFolders = defaults.stringArray(forKey: Keys.extraAppFolders) ?? []
        lastUpdateCheck = defaults.object(forKey: Keys.lastUpdateCheck) as? Date
        lastAppUpdateCheck = defaults.object(forKey: Keys.lastAppUpdateCheck) as? Date
        autoCheckAppUpdates = defaults.object(forKey: Keys.autoCheckAppUpdates) as? Bool ?? false
        appUpdatesInGlobalScan = defaults.object(forKey: Keys.appUpdatesInGlobalScan) as? Bool ?? false
        lastScan = defaults.object(forKey: Keys.lastScan) as? Date
        autoCleanBrokenStartupAgents = defaults.object(forKey: Keys.autoCleanBrokenStartupAgents) as? Bool ?? true
        healthMonitoring = defaults.object(forKey: Keys.healthMonitoring) as? Bool ?? true
        sampleIntervalSeconds = defaults.object(forKey: Keys.sampleIntervalSeconds) as? Int ?? 3
        activityHistoryEnabled = defaults.object(forKey: Keys.activityHistoryEnabled) as? Bool ?? true
        menuBarEnabled = defaults.object(forKey: Keys.menuBarEnabled) as? Bool ?? true
        let savedShowsCPU = defaults.object(forKey: Keys.menuBarShowsCPU) as? Bool ?? true
        let parsedMetrics: [MenuBarMetric]
        if let rawMetrics = defaults.stringArray(forKey: Keys.menuBarMetrics) {
            var seen = Set<MenuBarMetric>()
            parsedMetrics = rawMetrics.compactMap(MenuBarMetric.init(rawValue:)).filter { seen.insert($0).inserted }
        } else {
            parsedMetrics = savedShowsCPU ? [.cpu] : []
        }
        menuBarMetrics = parsedMetrics
        menuBarShowsCPU = parsedMetrics.contains(.cpu)
        backgroundMode = defaults.object(forKey: Keys.backgroundMode) as? Bool ?? false
        openAtLogin = defaults.object(forKey: Keys.openAtLogin) as? Bool ?? false
        memoryPressureAlert = defaults.object(forKey: Keys.memoryPressureAlert) as? Bool ?? true
        highCPUAlert = defaults.object(forKey: Keys.highCPUAlert) as? Bool ?? true
        highCPUThreshold = defaults.object(forKey: Keys.highCPUThreshold) as? Int ?? 85
        driveHealthAlert = defaults.object(forKey: Keys.driveHealthAlert) as? Bool ?? true
        externalDriveAlert = defaults.object(forKey: Keys.externalDriveAlert) as? Bool ?? false
        trashWatcherEnabled = defaults.object(forKey: Keys.trashWatcherEnabled) as? Bool ?? false
        skippedAppVersions = defaults.stringDictionary(forKey: Keys.skippedAppVersions) ?? [:]
        securityResolveHostnames = defaults.object(forKey: Keys.securityResolveHostnames) as? Bool ?? false
        aiOrganizerEnabled = defaults.object(forKey: Keys.aiOrganizerEnabled) as? Bool ?? false
        let savedPreset = AIProviderPreset(rawValue: defaults.string(forKey: Keys.aiProviderPreset) ?? "") ?? .deepseek
        aiProviderPreset = savedPreset
        aiBaseURL = defaults.string(forKey: Keys.aiBaseURL) ?? savedPreset.defaultBaseURL
        aiModel = defaults.string(forKey: Keys.aiModel) ?? savedPreset.defaultModel
        aiAllowRenames = defaults.object(forKey: Keys.aiAllowRenames) as? Bool ?? false
        aiCustomInstructions = defaults.string(forKey: Keys.aiCustomInstructions) ?? ""
        // Migrate values stored by earlier Purr builds so the pickers
        // always have a matching tag.
        if !Rules.trashAlertThresholdBytes.contains(Int64(trashThresholdMB) * 1_000_000) {
            trashThresholdMB = Rules.defaultTrashThresholdMB
        }
        if !Rules.Reminder.optionDays.contains(reminderIntervalDays) {
            reminderIntervalDays = Rules.Reminder.defaultDays
        }
        L10n.apply(language: language)
    }
}

private final class PathSnapshotBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    func set(_ value: [String]) { lock.lock(); storage = value; lock.unlock() }
    func get() -> [String] { lock.lock(); defer { lock.unlock() }; return storage }
}

@MainActor
final class IgnoreListStore: ObservableObject {
    @Published private(set) var paths: [String] = [] {
        didSet { snapshotBox.set(paths) }
    }
    private let snapshotBox = PathSnapshotBox()
    private let fileURL: URL

    nonisolated var pathsSnapshot: [String] {
        snapshotBox.get()
    }

    init(fileURL: URL = AppPaths.ignoreListFile) {
        self.fileURL = fileURL
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else {
            paths = []
            return
        }
        paths = decoded
    }

    func contains(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let canonical = FileSafety.canonicalPathPreservingLastComponent(path)
        let isLink = FileSafety.isSymbolicLink(url)
        return paths.contains { ignored in
            let expanded = (ignored as NSString).expandingTildeInPath
            let entry = FileSafety.canonicalPath(expanded)
            let blocksChild = !isLink && (FileSafety.isInsideCaseInsensitive(entry, root: canonical) || FileSafety.isInsideCaseInsensitive(expanded, root: path))
            return FileSafety.isInsideCaseInsensitive(canonical, root: entry) || FileSafety.isInsideCaseInsensitive(path, root: expanded) || blocksChild
        }
    }

    func add(_ url: URL) {
        let path = url.standardizedFileURL.path
        guard !paths.contains(path) else { return }
        paths.append(path)
        paths.sort()
        save()
    }

    func remove(_ path: String) {
        paths.removeAll { $0 == path }
        save()
    }

    func clear() {
        paths.removeAll()
        save()
    }

    private func save() {
        try? AppPaths.ensureSupportDirectory()
        if let data = try? JSONEncoder().encode(paths) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var events: [HistoryEvent] = []
    private let fileURL: URL
    private let limit = 200

    init(fileURL: URL = AppPaths.historyFile) {
        self.fileURL = fileURL
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([HistoryEvent].self, from: data) else {
            events = []
            return
        }
        events = decoded.sorted { $0.date > $1.date }
    }

    func record(_ event: HistoryEvent) {
        events.insert(event, at: 0)
        if events.count > limit { events = Array(events.prefix(limit)) }
        save()
    }

    func record(module: ModuleID, actionKey: String, outcome: OperationOutcome, detail: String? = nil, movedToTrash: Bool = true) {
        let state: String
        if outcome.cancelled {
            state = "Cancelled"
        } else if outcome.failureCount > 0 && outcome.successCount == 0 {
            state = "Failed"
        } else if outcome.failureCount > 0 {
            state = "Some items could not be removed"
        } else {
            state = "Completed"
        }
        record(HistoryEvent(
            date: outcome.finishedAt,
            module: module,
            action: actionKey,
            itemCount: outcome.successCount,
            bytes: outcome.touchedBytes,
            outcome: state,
            detail: detail,
            movedToTrash: movedToTrash
        ))
    }

    func clear() {
        events = []
        save()
    }

    func exportCSV() -> String {
        let iso = ISO8601DateFormatter()
        var lines = ["timestamp,module,action,items,bytes,outcome,detail"]
        for event in events {
            func esc(_ s: String) -> String {
                let cleaned = s.replacingOccurrences(of: "\"", with: "\"\"")
                return cleaned.contains(",") || cleaned.contains("\n") ? "\"\(cleaned)\"" : cleaned
            }
            lines.append([
                iso.string(from: event.date),
                esc(event.module.rawValue),
                esc(event.displayAction),
                String(event.itemCount),
                String(event.bytes),
                esc(event.displayOutcome),
                esc(event.detail ?? "")
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private func save() {
        try? AppPaths.ensureSupportDirectory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(events) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

enum AppPaths {
    /// Tests run with PURR_HOME pointing at a disposable fixture. The app
    /// itself always uses the real home directory.
    static var home: URL {
        if let override = ProcessInfo.processInfo.environment["PURR_HOME"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    static var appSupport: URL {
        home.appendingPathComponent("Library/Application Support/Purr", isDirectory: true)
    }

    /// Where the app formerly named Fettle kept its files.
    static var legacyAppSupport: URL {
        home.appendingPathComponent("Library/Application Support/Fettle", isDirectory: true)
    }

    /// Moves settings, ignore list, history and health readings from the old
    /// Fettle support folder. Never overwrites a folder Purr already created.
    @discardableResult
    static func migrateLegacySupportIfNeeded(legacy: URL? = nil, current: URL? = nil) -> Bool {
        let fm = FileManager.default
        let source = legacy ?? legacyAppSupport
        let destination = current ?? appSupport
        guard !fm.fileExists(atPath: destination.path), fm.fileExists(atPath: source.path) else { return false }
        do {
            try fm.moveItem(at: source, to: destination)
            return true
        } catch {
            return false
        }
    }

    static var settingsFile: URL { appSupport.appendingPathComponent("settings.json") }
    static var ignoreListFile: URL { appSupport.appendingPathComponent("ignore-list.json") }
    static var historyFile: URL { appSupport.appendingPathComponent("history.json") }
    static var healthHistoryFile: URL { appSupport.appendingPathComponent("health-history.json") }
    static var healthHistoryJSONLFile: URL { appSupport.appendingPathComponent("health-history.jsonl") }
    static var knownLaunchAgentsFile: URL { appSupport.appendingPathComponent("known-launch-agents.json") }
    static var exportsDirectory: URL { appSupport.appendingPathComponent("Exports", isDirectory: true) }

    static var library: URL { home.appendingPathComponent("Library", isDirectory: true) }
    static var caches: URL { library.appendingPathComponent("Caches", isDirectory: true) }
    static var logs: URL { library.appendingPathComponent("Logs", isDirectory: true) }
    static var diagnosticReports: URL { logs.appendingPathComponent("DiagnosticReports", isDirectory: true) }
    static var crashReporter: URL { library.appendingPathComponent("Application Support/CrashReporter", isDirectory: true) }
    static var temporaryItems: URL { caches.appendingPathComponent("TemporaryItems", isDirectory: true) }
    static var trash: URL {
        if let override = ProcessInfo.processInfo.environment["PURR_TRASH_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return home.appendingPathComponent(".Trash", isDirectory: true)
    }
    static var launchAgents: URL { library.appendingPathComponent("LaunchAgents", isDirectory: true) }
    static var preferences: URL { library.appendingPathComponent("Preferences", isDirectory: true) }

    /// Self-test runs used to create temporary UserDefaults suites in the real
    /// preferences folder. macOS kept an empty plist after the test removed its
    /// domain. Only empty files with one of these exact UUID domain names are artifacts.
    static func isLegacySelfTestPreference(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "plist" else { return false }
        let stem = url.deletingPathExtension().lastPathComponent
        for prefix in ["purr.startup-update.", "purr.migration."] {
            guard stem.hasPrefix(prefix) else { continue }
            if UUID(uuidString: String(stem.dropFirst(prefix.count))) != nil { return true }
        }
        return false
    }

    static func cleanUpLegacySelfTestPreferences() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: preferences,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for url in files where isLegacySelfTestPreference(url) {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true,
                  let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  plist.isEmpty else { continue }
            try? fm.removeItem(at: url)
        }
    }

    static var applicationSupport: URL { library.appendingPathComponent("Application Support", isDirectory: true) }
    static var applicationScripts: URL { library.appendingPathComponent("Application Scripts", isDirectory: true) }
    static var savedState: URL { library.appendingPathComponent("Saved Application State", isDirectory: true) }
    static var containers: URL { library.appendingPathComponent("Containers", isDirectory: true) }
    static var groupContainers: URL { library.appendingPathComponent("Group Containers", isDirectory: true) }
    static var webKit: URL { library.appendingPathComponent("WebKit", isDirectory: true) }
    static var httpStorages: URL { library.appendingPathComponent("HTTPStorages", isDirectory: true) }
    static var cookies: URL { library.appendingPathComponent("Cookies", isDirectory: true) }
    static var applications: URL { home.appendingPathComponent("Applications", isDirectory: true) }
    static var safari: URL { library.appendingPathComponent("Safari", isDirectory: true) }
    static var safariCaches: URL { caches.appendingPathComponent("com.apple.Safari", isDirectory: true) }
    static var sharedFileLists: URL { applicationSupport.appendingPathComponent("com.apple.sharedfilelist", isDirectory: true) }

    static var tmpDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["PURR_TMP_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let path = NSTemporaryDirectory()
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static var scanCacheDirectory: URL { appSupport.appendingPathComponent("scan-cache", isDirectory: true) }
    static var organizerHistoryFile: URL { appSupport.appendingPathComponent("organizer-history.json") }

    static func ensureSupportDirectory() throws {
        migrateLegacySupportIfNeeded()
        try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
    }
}

enum PathDisplay {
    static func short(_ path: String) -> String {
        let home = AppPaths.home.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    static func abbreviated(_ url: URL) -> String { short(url.path) }
}

enum Fmt {
    static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter
    }()

    static func bytes(_ value: Int64) -> String {
        if value <= 0 { return "0 KB" }
        let units: [(String, Double)] = [("TB", 1_000_000_000_000), ("GB", 1_000_000_000), ("MB", 1_000_000), ("KB", 1_000)]
        var chosen = units.last!
        for unit in units {
            if Double(value) >= unit.1 { chosen = unit; break }
        }
        let amount = Double(value) / chosen.1
        let number: String
        if amount >= 100 { number = String(format: "%.0f", amount) }
        else if amount >= 10 { number = String(format: "%.1f", amount) }
        else { number = String(format: "%.2f", amount) }
        let localized = L10n.languageCode == "nl" ? number.replacingOccurrences(of: ".", with: ",") : number
        return "\(localized) \(chosen.0)"
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond.isFinite, bytesPerSecond > 0 else { return "0 KB/s" }
        let clamped = min(bytesPerSecond, Double(Int64.max / 2))
        return bytes(Int64(clamped)) + "/s"
    }

    static func duration(_ interval: TimeInterval) -> String {
        if interval < 1 { return String(format: "%.0f ms", interval * 1000) }
        if interval < 60 { return String(format: "%.1f s", interval) }
        let minutes = Int(interval) / 60
        let seconds = Int(interval) % 60
        return "\(minutes)m \(seconds)s"
    }

    /// "today", "yesterday", "12 days ago" — whole calendar days, in the interface language.
    static func relativeDay(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ..<1: return L("today")
        case 1: return L("yesterday")
        default: return L("%d days ago", days)
        }
    }

    /// Joins names in the interface language: "A, B and C".
    static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " " + L("and") + " " + last
    }

    static func availableUpdates(_ count: Int) -> String {
        count == 1 ? L("1 update available") : L("%d updates available", count)
    }

    static func associatedFiles(_ count: Int) -> String {
        count == 1 ? L("1 associated file") : L("%d associated files", count)
    }

    static func items(_ count: Int) -> String {
        count == 1 ? L("1 item") : L("%d items", count)
    }

    static func relativeDate(_ date: Date) -> String {
        let seconds = Date().timeIntervalSince(date)
        if seconds < 60 { return L("Just now") }
        if seconds < 120 { return L("1 minute ago") }
        if seconds < 3_600 { return L("%d minutes ago", Int(seconds / 60)) }
        if seconds < 7_200 { return L("1 hour ago") }
        if seconds < 86_400 { return L("%d hours ago", Int(seconds / 3_600)) }
        if seconds < 172_800 { return L("Yesterday") }
        if seconds < 604_800 { return L("%d days ago", max(2, Int(seconds / 86_400))) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: L10n.languageCode == "nl" ? "nl_NL" : "en_US")
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    static func dateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: L10n.languageCode == "nl" ? "nl_NL" : "en_US")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    static func percent(_ fraction: Double) -> String {
        String(format: "%.0f%%", min(1, max(0, fraction)) * 100)
    }
}

enum SoundPlayer {
    static func playSuccess(enabled: Bool, name: String) {
        guard enabled else { return }
        let sound = NSSound(named: NSSound.Name(name)) ?? NSSound(named: "Glass")
        sound?.play()
    }
}
