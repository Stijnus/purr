import Foundation
import AppKit
import CoreServices

enum UninstallerScanner {
    struct Result: Sendable {
        var apps: [AppRecord]
        var skipped: [SkippedItem]
        var notes: [String]
        var duration: TimeInterval
    }

    private static let maxConcurrency = 6

    static func roots(extraFolders: [String]) -> [URL] {
        var roots: [URL]
        if let override = ProcessInfo.processInfo.environment["PURR_APPS_ROOT"], !override.isEmpty {
            roots = [URL(fileURLWithPath: override, isDirectory: true)]
        } else {
            roots = [URL(fileURLWithPath: "/Applications"), AppPaths.applications]
        }
        roots += extraFolders.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
        var seen = Set<String>()
        return roots.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    static func scan(
        extraFolders: [String] = [],
        ignoreList: [String],
        progress: @escaping @Sendable (ScanProgress) -> Void,
        cancelled: @escaping @Sendable () -> Bool
    ) -> Result {
        let started = Date()
        var skipped: [SkippedItem] = []
        var notes: [String] = []
        let scanRoots = roots(extraFolders: extraFolders)
        let appURLs = discoverApps(in: scanRoots, skipped: &skipped, cancelled: cancelled)
        let total = max(1, appURLs.count)
        let installedIDs = Set(appURLs.compactMap { FileSafety.appBundleInfo(at: $0)?.id })
        let caskMap = homebrewCaskMap()

        let lock = NSLock()
        var apps: [AppRecord] = []
        var scanSkipped: [SkippedItem] = []
        var completed = 0
        let semaphore = DispatchSemaphore(value: maxConcurrency)
        let group = DispatchGroup()
        let workerQueue = DispatchQueue(label: "com.purr.uninstaller.scan", qos: .userInitiated, attributes: .concurrent)

        for url in appURLs {
            if cancelled() { break }
            semaphore.wait()
            if cancelled() {
                semaphore.signal()
                break
            }
            group.enter()
            workerQueue.async {
                defer {
                    semaphore.signal()
                    group.leave()
                }
                if cancelled() { return }
                let outcome = inspectAppWithSkip(
                    at: url,
                    installedIDs: installedIDs,
                    caskMap: caskMap,
                    ignoreList: ignoreList
                )
                lock.lock()
                completed += 1
                let count = completed
                switch outcome {
                case .record(let record):
                    apps.append(record)
                case .skipped(let item):
                    scanSkipped.append(item)
                case .ignoredOwnApp:
                    break
                }
                lock.unlock()
                progress(ScanProgress(
                    fraction: 0.05 + 0.88 * Double(count) / Double(total),
                    message: L("Scanning %@…", url.deletingPathExtension().lastPathComponent)
                ))
            }
        }
        group.wait()
        skipped.append(contentsOf: scanSkipped)

        apps.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        notes.append(L("Purr scans top-level folders and one level of subfolders. Exact bundle-ID files are pre-selected (except app data); corroborated plain-name folders stay unchecked for manual review."))
        if !skipped.isEmpty { notes.append(L("Uninstaller scan skipped some folders")) }
        progress(ScanProgress(fraction: 0.98, message: L("Preparing…")))
        return Result(apps: apps, skipped: skipped, notes: notes, duration: Date().timeIntervalSince(started))
    }

    private enum InspectOutcome {
        case record(AppRecord)
        case skipped(SkippedItem)
        case ignoredOwnApp
    }

    /// Inspects a single `.app` bundle (used by both full scans and drag-and-drop).
    static func inspectApp(
        at url: URL,
        installedIDs: Set<String> = [],
        caskMap: [String: String]? = nil,
        ignoreList: [String]
    ) -> AppRecord? {
        let resolvedCasks = caskMap ?? homebrewCaskMap()
        if case .record(let record) = inspectAppWithSkip(
            at: url,
            installedIDs: installedIDs,
            caskMap: resolvedCasks,
            ignoreList: ignoreList
        ) {
            return record
        }
        return nil
    }

    private static func inspectAppWithSkip(
        at url: URL,
        installedIDs: Set<String>,
        caskMap: [String: String],
        ignoreList: [String]
    ) -> InspectOutcome {
        let ownBundlePath = FileSafety.canonicalPath(Bundle.main.bundleURL.standardizedFileURL.path)
        let ownBundleID = Bundle.main.bundleIdentifier?.lowercased()
        guard let info = FileSafety.appBundleInfo(at: url) else {
            return .skipped(SkippedItem(path: PathDisplay.short(url.path), reason: L("Could not read this app"), category: .app))
        }
        if FileSafety.canonicalPath(url.standardizedFileURL.path) == ownBundlePath || info.id.lowercased() == ownBundleID {
            return .ignoredOwnApp
        }
        let fingerprint = appFingerprint(url)
        let isSystem = info.id.hasPrefix("com.apple.") || url.path.hasPrefix("/System/")
        let running = SystemActions.isRunning(appAt: url)
        let vendor = vendorUninstaller(in: url)
        let bundleStem = url.deletingPathExtension().lastPathComponent
        let associations = associations(
            for: info.id,
            appName: info.name,
            bundleStem: bundleStem,
            ignoreList: ignoreList
        )
        let shared = sharedContainerNames(for: info.id, appName: info.name, installedIDs: installedIDs)
        let arch = detectArchitecture(at: url)
        let lastUsed = lastUsedDate(for: url)
        let isMAS = FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path)
        let caskToken = caskMap[url.lastPathComponent.lowercased()]
        let installSource: AppInstallSource
        if isMAS {
            installSource = .appStore
        } else if isSystem {
            installSource = .apple
        } else if caskToken != nil {
            installSource = .homebrew
        } else {
            installSource = .direct
        }

        let record = AppRecord(
            bundleURL: url,
            name: info.name,
            version: info.version,
            bundleID: info.id,
            size: fingerprint?.size ?? 0,
            isSystem: isSystem,
            isRunning: running,
            vendorUninstaller: vendor,
            accessError: fingerprint == nil ? L("Access denied while reading this app. It is not selected and cannot be removed.") : nil,
            fingerprint: fingerprint,
            associations: associations,
            source: PathDisplay.short(url.deletingLastPathComponent().path),
            teamID: nil,
            sharedContainers: shared,
            lastUsedDate: lastUsed,
            architecture: arch,
            installSource: installSource,
            homebrewCaskToken: caskToken
        )
        return .record(record)
    }

    static func appFingerprint(_ url: URL) -> FileFingerprint? {
        let info = FileSafety.lstatInfo(url)
        guard info.exists, info.isDirectory, !info.isSymlink else { return nil }
        let measured = FileSafety.directorySize(url, deadline: 15)
        let size: Int64
        if measured.complete || measured.size > 0 {
            size = measured.size
        } else {
            let du = Shell.run("/usr/bin/du", ["-sk", url.path], timeout: 25)
            if du.succeeded, let first = du.stdout.split(separator: "\t").first, let kb = Int64(first.trimmingCharacters(in: .whitespaces)) {
                size = kb * 1024
            } else {
                size = measured.size
            }
        }
        return FileFingerprint(size: size, modified: info.modified, isDirectory: true, childCount: nil)
    }

    /// Discovers `.app` bundles directly in `roots` AND one level deep inside
    /// non-symlink subfolders (e.g. `/Applications/Utilities`, Setapp, vendor suites).
    static func discoverApps(
        in roots: [URL],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [URL] {
        var result: [URL] = []
        var seen = Set<String>()

        func consider(_ url: URL) {
            if FileSafety.isSymbolicLink(url) {
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("Symbolic links"), category: .app))
                return
            }
            let canonical = url.standardizedFileURL.path
            if seen.insert(canonical).inserted {
                result.append(url)
            }
        }

        for root in roots {
            guard FileManager.default.fileExists(atPath: root.path) else { continue }
            for url in FileSafety.children(of: root) {
                if cancelled() { break }
                if url.pathExtension.lowercased() == "app" {
                    consider(url)
                } else if FileSafety.isDirectory(url) && !FileSafety.isSymbolicLink(url) {
                    // One level of subfolders inside Applications (skip package bundles).
                    let ext = url.pathExtension.lowercased()
                    if ["bundle", "framework", "pkg", "mpkg", "xcarchive", "photoslibrary"].contains(ext) {
                        continue
                    }
                    for child in FileSafety.children(of: url) {
                        if cancelled() { break }
                        guard child.pathExtension.lowercased() == "app" else { continue }
                        consider(child)
                    }
                }
            }
        }
        return result.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    // MARK: Architecture (pure Mach-O header reader)

    static func detectArchitecture(at appURL: URL) -> AppArchitecture {
        let infoURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let execName = plist["CFBundleExecutable"] as? String, !execName.isEmpty else {
            return .unknown
        }
        let execURL = appURL.appendingPathComponent("Contents/MacOS/\(execName)")
        return detectMachOArchitecture(at: execURL)
    }

    static func detectMachOArchitecture(at binaryURL: URL) -> AppArchitecture {
        guard let handle = try? FileHandle(forReadingFrom: binaryURL) else { return .unknown }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 4096), header.count >= 8 else { return .unknown }
        return parseMachOHeader(header)
    }

    static func parseMachOHeader(_ data: Data) -> AppArchitecture {
        guard data.count >= 8 else { return .unknown }
        let cpuARM64: UInt32 = 0x0100000C
        let cpuX86_64: UInt32 = 0x01000007
        let cpuX86: UInt32 = 0x00000007

        func readUInt32BE(_ offset: Int) -> UInt32 {
            (UInt32(data[offset]) << 24)
                | (UInt32(data[offset + 1]) << 16)
                | (UInt32(data[offset + 2]) << 8)
                | UInt32(data[offset + 3])
        }

        func readUInt32LE(_ offset: Int) -> UInt32 {
            UInt32(data[offset])
                | (UInt32(data[offset + 1]) << 8)
                | (UInt32(data[offset + 2]) << 16)
                | (UInt32(data[offset + 3]) << 24)
        }

        let magicBE = readUInt32BE(0)
        // Fat binary (universal): 0xCAFEBABE (32-bit arch headers) or 0xCAFEBABF (64-bit arch headers)
        if magicBE == 0xCAFEBABE || magicBE == 0xCAFEBABF {
            let count = min(16, Int(readUInt32BE(4)))
            let stride = magicBE == 0xCAFEBABF ? 32 : 20
            var hasARM = false
            var hasIntel = false
            for i in 0..<count {
                let offset = 8 + i * stride
                guard offset + 4 <= data.count else { break }
                let cpuType = readUInt32BE(offset)
                if cpuType == cpuARM64 { hasARM = true }
                if cpuType == cpuX86_64 || cpuType == cpuX86 { hasIntel = true }
            }
            if hasARM && hasIntel { return .universal }
            if hasARM { return .appleSilicon }
            if hasIntel { return .intel }
            return .unknown
        }

        // Thin Mach-O 64-bit or 32-bit little-endian (on Apple Silicon / Intel)
        let magicLE = readUInt32LE(0)
        if magicLE == 0xFEEDFACF || magicLE == 0xFEEDFACE {
            let cpuType = readUInt32LE(4)
            if cpuType == cpuARM64 { return .appleSilicon }
            if cpuType == cpuX86_64 || cpuType == cpuX86 { return .intel }
        }
        return .unknown
    }

    // MARK: Last used date

    static func lastUsedDate(for appURL: URL) -> Date? {
        if let mdItem = MDItemCreateWithURL(kCFAllocatorDefault, appURL as CFURL),
           let raw = MDItemCopyAttribute(mdItem, kMDItemLastUsedDate),
           let date = raw as? Date {
            return date
        }
        if let values = try? appURL.resourceValues(forKeys: [.contentAccessDateKey]),
           let accessed = values.contentAccessDate {
            return accessed
        }
        return nil
    }

    // MARK: Homebrew Cask detection

    static func caskroomRoots() -> [URL] {
        if let override = ProcessInfo.processInfo.environment["PURR_CASKROOM_ROOT"], !override.isEmpty {
            return [URL(fileURLWithPath: override, isDirectory: true)]
        }
        if ProcessInfo.processInfo.environment["PURR_HOME"] != nil {
            return []
        }
        return [
            URL(fileURLWithPath: "/opt/homebrew/Caskroom", isDirectory: true),
            URL(fileURLWithPath: "/usr/local/Caskroom", isDirectory: true)
        ]
    }

    /// Maps lowercased `.app` bundle filename (e.g. `"visual studio code.app"`) to
    /// its Homebrew Cask token (e.g. `"visual-studio-code"`).
    static func homebrewCaskMap(roots: [URL]? = nil) -> [String: String] {
        let fm = FileManager.default
        let scanRoots = roots ?? caskroomRoots()
        var map: [String: String] = [:]
        for root in scanRoots where fm.fileExists(atPath: root.path) {
            for caskDir in FileSafety.children(of: root) where FileSafety.isDirectory(caskDir) {
                let token = caskDir.lastPathComponent
                guard !token.hasPrefix(".") else { continue }
                // 1) Inspect version subdirectories for *.app bundles or wrapper symlinks.
                for child in FileSafety.children(of: caskDir) {
                    if child.lastPathComponent == ".metadata" { continue }
                    if child.pathExtension.lowercased() == "app" {
                        map[child.lastPathComponent.lowercased()] = token
                    } else if FileSafety.isDirectory(child) {
                        for item in FileSafety.children(of: child) where item.pathExtension.lowercased() == "app" {
                            map[item.lastPathComponent.lowercased()] = token
                        }
                    }
                }
                // 2) Inspect .metadata JSON cask manifest for `artifacts[].app` entries.
                let metaDir = caskDir.appendingPathComponent(".metadata", isDirectory: true)
                if fm.fileExists(atPath: metaDir.path) {
                    for appName in caskAppNamesFromMetadata(metaDir: metaDir) {
                        map[appName.lowercased()] = token
                    }
                }
            }
        }
        return map
    }

    static func caskAppNamesFromMetadata(metaDir: URL) -> [String] {
        var found: [String] = []
        guard let enumerator = FileManager.default.enumerator(
            at: metaDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return found }
        var checked = 0
        for case let url as URL in enumerator {
            if checked > 20 { break }
            let ext = url.pathExtension.lowercased()
            guard ext == "json" || ext == "rb" else { continue }
            checked += 1
            if ext == "json", let data = try? Data(contentsOf: url),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let artifacts = obj["artifacts"] as? [[String: Any]] {
                for artifact in artifacts {
                    if let apps = artifact["app"] as? [Any] {
                        for entry in apps {
                            if let name = entry as? String, name.lowercased().hasSuffix(".app") {
                                found.append(URL(fileURLWithPath: name).lastPathComponent)
                            } else if let dict = entry as? [String: Any],
                                      let target = dict["target"] as? String,
                                      target.lowercased().hasSuffix(".app") {
                                found.append(URL(fileURLWithPath: target).lastPathComponent)
                            }
                        }
                    }
                }
            } else if ext == "rb", let text = try? String(contentsOf: url, encoding: .utf8) {
                let pattern = #"app\s+["']([^"']+\.app)["']"#
                if let regex = try? NSRegularExpression(pattern: pattern) {
                    let range = NSRange(text.startIndex..., in: text)
                    for match in regex.matches(in: text, range: range) where match.numberOfRanges >= 2 {
                        if let r = Range(match.range(at: 1), in: text) {
                            found.append(URL(fileURLWithPath: String(text[r])).lastPathComponent)
                        }
                    }
                }
            }
        }
        return found
    }

    // MARK: Associations

    private static let protectedPlainAssociationNames: Set<String> = [
        "apple", "purr", "system", "library", "adobe", "google", "microsoft",
        "mozilla", "apple inc", "utilities", "application support", "caches",
        "logs", "preferences", "containers", "group containers", "keychains",
        "mail", "messages", "safari", "finder", "dock", "xcode", "docker",
        "python", "node", "nodejs", "homebrew", "brew", "git", "github",
        "swift", "rust", "cargo", "java", "ruby", "go", "golang", "claude",
        "openai", "anthropic", "ollama", "google chrome", "firefox"
    ]

    static func associations(
        for bundleID: String,
        appName: String,
        bundleStem: String? = nil,
        ignoreList: [String]
    ) -> [ScanItem] {
        let library = AppPaths.library
        var candidates: [(URL, ItemCategory, Bool)] = [
            (AppPaths.caches.appendingPathComponent(bundleID), .appCache, false),
            (AppPaths.logs.appendingPathComponent(bundleID), .appLogs, false),
            (AppPaths.preferences.appendingPathComponent(bundleID + ".plist"), .appPreferences, false),
            (AppPaths.applicationSupport.appendingPathComponent(bundleID), .appSupport, true),
            (AppPaths.savedState.appendingPathComponent(bundleID + ".savedState"), .appSupport, true),
            (AppPaths.containers.appendingPathComponent(bundleID), .appData, true),
            (AppPaths.webKit.appendingPathComponent(bundleID), .appSupport, false),
            (AppPaths.httpStorages.appendingPathComponent(bundleID), .appSupport, false),
            (AppPaths.cookies.appendingPathComponent(bundleID + ".binarycookies"), .appSupport, false),
            (library.appendingPathComponent("Application Scripts").appendingPathComponent(bundleID), .appSupport, false),
            (AppPaths.launchAgents.appendingPathComponent(bundleID + ".plist"), .appLaunchAgent, false),
        ]
        for root in Rules.Leftovers.userRoots where root.appendsBundleID {
            let url = AppPaths.library
                .appendingPathComponent(root.relativeToLibrary, isDirectory: true)
                .appendingPathComponent(bundleID)
            candidates.append((url, .appSupport, false))
        }

        var items: [ScanItem] = []
        var seenCanonical = Set<String>()
        for (url, category, isData) in candidates {
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            if FileSafety.isSymbolicLink(url) { continue }
            if DiskCleanupScanner.isIgnored(url, ignoreList) { continue }
            let canonical = FileSafety.canonicalPathPreservingLastComponent(url.path).lowercased()
            guard seenCanonical.insert(canonical).inserted else { continue }
            guard let fingerprint = FileSafety.fingerprint(of: url) else { continue }
            var item = ScanItem.make(
                url: url,
                category: category,
                size: fingerprint.size,
                fingerprint: fingerprint,
                location: PathDisplay.short(url.deletingLastPathComponent().path),
                detail: category == .appData ? L("This item contains app data. Review it carefully.") : L("Exact identifier match"),
                evidence: [L("Matched bundle identifier %@.", bundleID)],
                bundleID: bundleID,
                appName: appName,
                isAppData: isData,
                scope: .uninstaller
            )
            item.isAppData = isData
            items.append(item)
        }

        // Corroborated plain-name directories (e.g. ~/Library/Application Support/Slack,
        // ~/Library/Caches/Discord). Always marked `isDeepScanCandidate = true` so
        // Review leaves them unchecked by default for explicit user confirmation.
        if !bundleID.hasPrefix("com.apple.") {
            var plainNames: [String] = []
            for raw in [appName, bundleStem ?? ""] {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let lower = trimmed.lowercased()
                let alphaNum = lower.filter { $0.isLetter || $0.isNumber }
                guard alphaNum.count >= 4,
                      !alphaNum.allSatisfy(\.isNumber),
                      !protectedPlainAssociationNames.contains(lower),
                      !protectedPlainAssociationNames.contains(alphaNum),
                      !FileSafety.isBundleIdentifierLike(trimmed) else { continue }
                if !plainNames.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                    plainNames.append(trimmed)
                }
            }

            let plainRoots: [(URL, ItemCategory, Bool)] = [
                (AppPaths.applicationSupport, .appSupport, true),
                (AppPaths.caches, .appCache, false),
                (AppPaths.logs, .appLogs, false)
            ]

            for candidateName in plainNames {
                for (root, category, isData) in plainRoots {
                    let url = root.appendingPathComponent(candidateName, isDirectory: true)
                    guard FileManager.default.fileExists(atPath: url.path) else { continue }
                    guard FileSafety.isDirectory(url), !FileSafety.isSymbolicLink(url) else { continue }
                    if DiskCleanupScanner.isIgnored(url, ignoreList) { continue }
                    guard FileSafety.isPathAllowed(url, scope: .uninstaller) else { continue }
                    let canonical = FileSafety.canonicalPathPreservingLastComponent(url.path).lowercased()
                    guard seenCanonical.insert(canonical).inserted else { continue }
                    guard let fingerprint = FileSafety.fingerprint(of: url) else { continue }
                    var item = ScanItem.make(
                        url: url,
                        category: category,
                        size: fingerprint.size,
                        fingerprint: fingerprint,
                        location: PathDisplay.short(root.path),
                        detail: L("Matched by app name. Left unchecked by default — review before removing."),
                        evidence: [L("Matched app name \"%@\".", candidateName)],
                        bundleID: bundleID,
                        appName: appName,
                        isDeepScanCandidate: true,
                        isAppData: isData,
                        scope: .uninstaller
                    )
                    item.isAppData = isData
                    items.append(item)
                }
            }
        }

        return items.sorted { $0.size > $1.size }
    }

    static func sharedContainerNames(for bundleID: String, appName: String, installedIDs: Set<String>) -> [String] {
        let groupRoot = AppPaths.groupContainers
        let children = FileSafety.children(of: groupRoot)
        let vendorPrefix = bundleID.split(separator: ".").prefix(2).joined(separator: ".").lowercased()
        let hasSiblingVendorApp = !vendorPrefix.isEmpty && installedIDs.contains {
            let lower = $0.lowercased()
            return lower != bundleID.lowercased() && lower.hasPrefix(vendorPrefix + ".")
        }
        let compactName = appName.lowercased().replacingOccurrences(of: " ", with: "")
        var names: [String] = []
        for url in children {
            let name = url.lastPathComponent
            let lowerName = name.lowercased()
            if lowerName.contains(bundleID.lowercased()) || (compactName.count >= 4 && lowerName.contains(compactName)) {
                names.append(name)
                continue
            }
            if hasSiblingVendorApp && lowerName.contains(vendorPrefix + ".") {
                names.append(name)
            }
        }
        return Array(names.prefix(8))
    }

    // MARK: Vendor uninstaller

    static func vendorUninstaller(in appURL: URL) -> URL? {
        let fm = FileManager.default
        let candidates = ["Contents/Resources", "Contents/Helpers", "Contents/MacOS", "Contents/Library", ""]
        for relative in candidates {
            let directory = relative.isEmpty ? appURL : appURL.appendingPathComponent(relative, isDirectory: true)
            guard fm.fileExists(atPath: directory.path) else { continue }
            for child in FileSafety.children(of: directory) {
                let name = child.lastPathComponent.lowercased()
                if child.pathExtension.lowercased() == "app" && (name.contains("uninstall") || name.contains("remove")) {
                    return child
                }
            }
        }
        return nil
    }

    // MARK: Leftovers from removed apps

    static func scanRemovedAppLeftovers(
        extraFolders: [String] = [],
        deepScan: Bool = false,
        ignoreList: [String],
        progress: @escaping @Sendable (ScanProgress) -> Void,
        cancelled: @escaping @Sendable () -> Bool
    ) -> ScanReport {
        progress(ScanProgress(fraction: 0.2, message: L("Looking for %@…", L("Leftovers from removed apps"))))
        let extraRoots = extraFolders.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
        let options = MaintenanceScanner.Options(
            includeAliases: false,
            includeLaunchAgents: false,
            includeBrokenPreferences: false,
            deepScan: deepScan,
            extraAppRoots: extraRoots
        )
        let report = MaintenanceScanner.scan(
            options: options,
            ignoreList: ignoreList,
            progress: { progress($0) },
            cancelled: cancelled
        )
        var items = report.items.filter { $0.category == .leftover }
        items = items.filter { !$0.isInformational }
        var seen = Set<String>()
        items = items.filter { seen.insert($0.id).inserted }
        progress(ScanProgress(fraction: 0.95, message: L("Preparing…")))
        let note = deepScan
            ? L("Deep scan is on. Single-location leftovers and matching app-name folders are listed for manual review and are never selected automatically.")
            : L("Removed apps leave a receipt only if they were installed by an installer. Purr confirms a leftover only when an identifier is clearly unowned and appears in two or more standard locations.")
        return ScanReport(scannedAt: Date(), items: items, skipped: report.skipped, notes: [note], duration: report.duration)
    }
}
