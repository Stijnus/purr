import Foundation

// MARK: - Cached scan payloads

struct CachedSpaceMap: Codable, Sendable {
    var rootPath: String
    var node: DiskMapNode
    var truncated: Bool
    var skipped: [SkippedItem]
    var scannedAt: Date
}

struct CachedDiskReports: Codable, Sendable {
    var cleanupReport: ScanReport?
    var largeFilesReport: ScanReport?
    var largeFileRootPath: String?
    var largeFileMinimumSizeMB: Int64?
    var largeFileIncludeLibrary: Bool?
    var projectArtifactsReport: ScanReport? = nil
    var projectArtifactsRootPath: String? = nil
}

struct CachedPrivacyScan: Codable, Sendable {
    var report: ScanReport
    var profiles: [BrowserProfileSummary]
    var recentItems: [RecentItemSummary]
    var tccCategories: [TCCPermissionCategory]
    var notes: [String]
}

struct CachedUninstallerScan: Codable, Sendable {
    var apps: [AppRecord]
    var skipped: [SkippedItem]
    var notes: [String]
    var scannedAt: Date
}

struct CachedUpdaterScan: Codable, Sendable {
    var records: [AppUpdateRecord]
    var skipped: [SkippedItem]
    var notes: [String]
    var scannedAt: Date
    var homebrew: HomebrewSnapshot? = nil
    var cliTools: CLIToolsSnapshot? = nil
}

struct CachedExtensionsScan: Codable, Sendable {
    var records: [ExtensionRecord]
    var skipped: [SkippedItem]
    var notes: [String]
    var profiles: [String]
    var scannedAt: Date
}

struct CachedLoginItemsScan: Codable, Sendable {
    var records: [LoginRecord]
    var skipped: [SkippedItem]
    var notes: [String]
    var readableBackgroundItems: Bool
    var scannedAt: Date
}

/// Local-only persistence for scan results and Disk Space Maps under
/// `~/Library/Application Support/Purr/scan-cache/`.
///
/// Reopening Purr restores previous scan results and space maps immediately
/// without blocking launch or re-walking the disk. Every destructive action
/// still re-validates live file fingerprints through `FileSafety.validate`
/// right before touching disk.
final class ScanCacheStore: @unchecked Sendable {
    static let shared = ScanCacheStore()

    static let defaultMaxAge: TimeInterval = 7 * 86_400
    static let spaceMapMaxAge: TimeInterval = 14 * 86_400
    static let maxCachedSpaceMaps = 6

    private let directoryProvider: @Sendable () -> URL
    private let ioQueue = DispatchQueue(label: "com.purr.scan-cache", qos: .utility)

    init(directoryProvider: @escaping @Sendable () -> URL = { AppPaths.scanCacheDirectory }) {
        self.directoryProvider = directoryProvider
    }

    enum Key: String {
        case spaceMaps = "space-maps.json"
        case diskReports = "disk-reports.json"
        case maintenance = "maintenance.json"
        case privacy = "privacy.json"
        case uninstaller = "uninstaller.json"
        case updater = "updater.json"
        case extensions = "extensions.json"
        case loginItems = "login-items.json"
    }

    private func fileURL(for key: Key) -> URL {
        directoryProvider().appendingPathComponent(key.rawValue)
    }

    func save<T: Encodable & Sendable>(_ value: T, for key: Key) {
        let url = fileURL(for: key)
        ioQueue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            if let data = try? encoder.encode(value) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func remove(for key: Key) {
        let url = fileURL(for: key)
        ioQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func load<T: Decodable>(_ type: T.Type, for key: Key) -> T? {
        let url = fileURL(for: key)
        return ioQueue.sync {
            guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
            return try? JSONDecoder().decode(T.self, from: data)
        }
    }

    func loadSpaceMaps(maxAge: TimeInterval = ScanCacheStore.spaceMapMaxAge) -> [String: CachedSpaceMap] {
        guard let map = load([String: CachedSpaceMap].self, for: .spaceMaps) else { return [:] }
        let cutoff = Date().addingTimeInterval(-maxAge)
        return map.filter { $0.value.scannedAt >= cutoff }
    }

    func saveSpaceMaps(_ maps: [String: CachedSpaceMap]) {
        // Keep the newest N mapped roots so cache stays compact.
        let sorted = maps.sorted { $0.value.scannedAt > $1.value.scannedAt }
        let kept = Array(sorted.prefix(Self.maxCachedSpaceMaps))
        let trimmed = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        save(trimmed, for: .spaceMaps)
    }

    func clearAll() {
        let dir = directoryProvider()
        ioQueue.async {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    func flush() {
        ioQueue.sync {}
    }
}
