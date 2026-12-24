import Foundation
import AppKit

enum LargeFileType: String, CaseIterable, Identifiable, Sendable {
    case all, video, diskImage, archive, audio, document, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L("All types")
        case .video: return L("Videos")
        case .diskImage: return L("Disk images")
        case .archive: return L("Archives")
        case .audio: return L("Audio")
        case .document: return L("Documents")
        case .other: return L("Other")
        }
    }

    static func classify(extension rawExt: String) -> LargeFileType {
        switch rawExt.lowercased() {
        case "mp4", "mov", "mkv", "avi", "webm", "m4v", "prores", "wmv", "flv": return .video
        case "dmg", "iso", "img", "sparseimage", "sparsebundle", "pkg", "xip", "vmdk", "qcow2", "raw": return .diskImage
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst": return .archive
        case "mp3", "wav", "aiff", "flac", "m4a", "aac", "ogg", "alac": return .audio
        case "pdf", "psd", "ai", "sketch", "fig", "docx", "xlsx", "pptx", "pages", "key", "numbers", "epub": return .document
        default: return .other
        }
    }
}

enum LargeFileAge: String, CaseIterable, Identifiable, Sendable {
    case any, days30, months6, year1

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: return L("Any age")
        case .days30: return L("Older than 30 days")
        case .months6: return L("Older than 6 months")
        case .year1: return L("Older than 1 year")
        }
    }

    var minimumAgeDays: Double? {
        switch self {
        case .any: return nil
        case .days30: return 30
        case .months6: return 180
        case .year1: return 365
        }
    }
}

enum LargeFileSort: String, CaseIterable, Identifiable, Sendable {
    case largest, oldest, newest, name

    var id: String { rawValue }

    var title: String {
        switch self {
        case .largest: return L("Largest first")
        case .oldest: return L("Oldest first")
        case .newest: return L("Newest first")
        case .name: return L("Name")
        }
    }
}

enum DiskCleanupScanner {
    struct Options: Sendable {
        var includeTrash = true
        var externalVolume: URL? = nil
        var includeTemporary = true
        var includeDeveloperCaches = true
        var includeAIData = true
        var includeOldInstallers = true
    }

    struct LargeFileOptions: Sendable {
        var includeLibrary = false
        var fileType: LargeFileType = .all
        var ageFilter: LargeFileAge = .any
        var sort: LargeFileSort = .largest
        var maxResults = 500
    }

    static let logAgeDays: Double = 7
    static let crashAgeDays: Double = 3
    static let temporaryAgeDays: Double = 3
    static let installerAgeDays: Double = 7
    static let maxLogItems = 2_000

    static func scan(
        options: Options = Options(),
        ignoreList: [String],
        progress: @escaping @Sendable (ScanProgress) -> Void,
        cancelled: @escaping @Sendable () -> Bool
    ) -> ScanReport {
        let started = Date()
        var items: [ScanItem] = []
        var skipped: [SkippedItem] = []
        var notes: [String] = []

        if let volume = options.externalVolume {
            scanExternal(volume: volume, ignoreList: ignoreList, items: &items, skipped: &skipped, notes: &notes, progress: progress, cancelled: cancelled)
        } else {
            let caches = scanCaches(ignoreList: ignoreList, skipped: &skipped, progress: progress, cancelled: cancelled)
            items += caches

            if options.includeDeveloperCaches {
                progress(ScanProgress(fraction: 0.36, message: L("Scanning %@…", L("Developer caches"))))
                if cancelled() { return report(started: started, items: items, skipped: skipped, notes: notes) }
                let devItems = scanDeveloperCaches(ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
                // Remove any generic ~/Library/Caches duplicate (such as Homebrew) when claimed by Developer caches.
                let devPaths = Set(devItems.map { FileSafety.canonicalPathPreservingLastComponent($0.path) })
                items.removeAll { $0.category == .cache && devPaths.contains(FileSafety.canonicalPathPreservingLastComponent($0.path)) }
                items += devItems
            }

            if options.includeAIData {
                progress(ScanProgress(fraction: 0.44, message: L("Scanning %@…", L("AI & local models"))))
                if cancelled() { return report(started: started, items: items, skipped: skipped, notes: notes) }
                items += scanAIData(ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
            }

            if options.includeOldInstallers {
                progress(ScanProgress(fraction: 0.50, message: L("Scanning %@…", L("Old installers"))))
                if cancelled() { return report(started: started, items: items, skipped: skipped, notes: notes) }
                items += scanOldInstallers(ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
            }

            progress(ScanProgress(fraction: 0.58, message: L("Scanning %@…", L("Logs"))))
            if cancelled() { return report(started: started, items: items, skipped: skipped, notes: notes) }
            items += scanLogs(ignoreList: ignoreList, skipped: &skipped, notes: &notes, cancelled: cancelled)

            progress(ScanProgress(fraction: 0.68, message: L("Scanning %@…", L("Crash reports"))))
            if cancelled() { return report(started: started, items: items, skipped: skipped, notes: notes) }
            items += scanCrashReports(ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)

            if options.includeTemporary {
                progress(ScanProgress(fraction: 0.76, message: L("Scanning %@…", L("Temporary files"))))
                if cancelled() { return report(started: started, items: items, skipped: skipped, notes: notes) }
                items += scanTemporary(ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
            }

            if options.includeTrash {
                progress(ScanProgress(fraction: 0.84, message: L("Scanning %@…", L("Trash"))))
                if cancelled() { return report(started: started, items: items, skipped: skipped, notes: notes) }
                items += scanTrash(ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
            }

            // Record protected areas that were deliberately not traversed.
            let backups = AppPaths.applicationSupport.appendingPathComponent("MobileSync/Backup", isDirectory: true)
            if FileManager.default.fileExists(atPath: backups.path) {
                skipped.append(SkippedItem(path: PathDisplay.short(backups.path), reason: L("Backups"), category: nil))
            }
            for personal in ["Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music"] {
                let url = AppPaths.home.appendingPathComponent(personal, isDirectory: true)
                if FileManager.default.fileExists(atPath: url.path) {
                    skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("Personal documents"), category: nil))
                }
            }
            notes.append(L("This scan is limited to your own caches, developer/AI tool caches, old installers, logs, crash reports and temporary files. It does not read other users' data."))
        }

        progress(ScanProgress(fraction: 0.95, message: L("Preparing…")))
        items.sort { lhs, rhs in
            if lhs.category != rhs.category {
                return categoryOrder(lhs.category) < categoryOrder(rhs.category)
            }
            if lhs.size != rhs.size { return lhs.size > rhs.size }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return report(started: started, items: items, skipped: skipped, notes: notes)
    }

    private static func report(started: Date, items: [ScanItem], skipped: [SkippedItem], notes: [String]) -> ScanReport {
        ScanReport(scannedAt: Date(), items: dedupe(items), skipped: skipped, notes: notes, duration: Date().timeIntervalSince(started))
    }

    private static func dedupe(_ items: [ScanItem]) -> [ScanItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }

    static func categoryOrder(_ category: ItemCategory) -> Int {
        switch category {
        case .cache: return 0
        case .developerCache: return 1
        case .aiData: return 2
        case .oldInstaller: return 3
        case .logs: return 4
        case .crashReports: return 5
        case .temporary: return 6
        case .largeFile: return 7
        case .trash: return 8
        default: return 9
        }
    }

    private static func listChildren(of root: URL, category: ItemCategory, skipped: inout [SkippedItem]) -> [URL] {
        switch FileSafety.childrenReportingErrors(of: root) {
        case .success(let urls):
            return urls
        case .failure(let error):
            if !FileSafety.isMissingFileError(error) {
                skipped.append(SkippedItem(
                    path: PathDisplay.short(root.path),
                    reason: permissionReason(error),
                    category: category,
                    unreadable: true
                ))
            }
            return []
        }
    }

    // MARK: Human-friendly cache metadata

    private static let knownCacheDescriptions: [String: (name: String, detail: String)] = [
        "com.spotify.client": ("Spotify", L("Streaming audio and artwork cache — regrows as you listen.")),
        "com.google.Chrome": ("Google Chrome", L("Browser HTTP and shader cache — safe to remove, regenerates while browsing.")),
        "Google": ("Google", L("Chrome and Google app disk caches — regenerates while browsing.")),
        "com.apple.Safari": ("Safari", L("Safari webpage and favicon cache — safe to remove, does not sign you out.")),
        "Firefox": ("Firefox", L("Firefox HTTP disk cache — regenerates while browsing.")),
        "com.brave.Browser": ("Brave", L("Brave browser HTTP cache — regenerates while browsing.")),
        "BraveSoftware": ("Brave", L("Brave browser disk caches — regenerates while browsing.")),
        "company.thebrowser.Browser": ("Arc", L("Arc browser cache — regenerates while browsing.")),
        "com.microsoft.VSCode": ("Visual Studio Code", L("Editor extension and language-server cache — rebuilt when VS Code opens.")),
        "com.microsoft.VSCode.ShipIt": ("VS Code Updater", L("Downloaded VS Code update archive — safe to remove after updating.")),
        "com.tinyspeck.slackmacgap": ("Slack", L("Slack workspace asset cache — re-downloads on next open.")),
        "com.hnc.Discord": ("Discord", L("Discord media and avatar cache — regrows as you browse channels.")),
        "com.figma.Desktop": ("Figma", L("Cached design assets and GPU shaders — re-fetches from Figma when opened.")),
        "com.apple.bird": ("iCloud Drive Cache", L("iCloud Drive staging metadata — macOS recreates it as needed.")),
        "GeoServices": ("Apple Maps Tiles", L("Cached map tiles and routing data — re-downloads when Maps is used.")),
        "com.apple.helpd": ("macOS Help Cache", L("Indexed help viewer pages — macOS rebuilds automatically.")),
        "ms-playwright": ("Playwright Browsers", L("Downloaded browser binaries for automated testing — re-downloadable via npx playwright install.")),
        "pip": ("Python pip Cache", L("Cached Python wheels and source tarballs — safe to clear.")),
        "Yarn": ("Yarn Cache", L("Cached JavaScript packages — re-downloaded on install.")),
        "CocoaPods": ("CocoaPods Cache", L("Cached iOS/macOS pod archives — safe to clear.")),
        "Homebrew": ("Homebrew Cache", L("Downloaded Homebrew bottles and archives — safe to clear.")),
    ]

    static func describeCache(folderName: String) -> (displayName: String, detail: String, bundleID: String?) {
        if let known = knownCacheDescriptions[folderName] {
            let bundle = FileSafety.isBundleIdentifierLike(folderName) ? folderName : nil
            return (known.name, known.detail, bundle)
        }
        if FileSafety.isBundleIdentifierLike(folderName) {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: folderName),
               let info = FileSafety.appBundleInfo(at: appURL) {
                return (info.name, L("App cache for %@ — regenerated automatically when the app runs.", info.name), folderName)
            }
            if folderName.hasSuffix(".ShipIt") {
                let base = String(folderName.dropLast(7))
                if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: base),
                   let info = FileSafety.appBundleInfo(at: appURL) {
                    return (L("%@ Updater", info.name), L("Downloaded update staging cache — safe to remove after updating."), base)
                }
            }
            return (folderName, L("Regenerated automatically by macOS or the app."), folderName)
        }
        return (folderName, L("Regenerated automatically by macOS or the app."), nil)
    }

    // MARK: User caches

    static func scanCaches(
        ignoreList: [String],
        skipped: inout [SkippedItem],
        progress: @escaping @Sendable (ScanProgress) -> Void,
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        let root = AppPaths.caches
        let children = listChildren(of: root, category: .cache, skipped: &skipped)
        var items: [ScanItem] = []
        let total = max(1, children.count)
        for (index, url) in children.enumerated() {
            if cancelled() { break }
            progress(ScanProgress(fraction: 0.05 + 0.30 * Double(index) / Double(total), message: L("Scanning caches…")))
            let name = url.lastPathComponent
            if name == "TemporaryItems" { continue }
            if name == "com.fettle.app" || name.hasPrefix("com.fettle.") { continue }
            if name == "CloudKit" { continue }
            if blocksIgnored(url, ignoreList) {
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .cache))
                continue
            }
            if FileSafety.isSymbolicLink(url) {
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("Symbolic links"), category: .cache))
                continue
            }
            guard let fingerprint = FileSafety.fingerprint(of: url), fingerprint.size > 0 else { continue }
            let meta = describeCache(folderName: name)
            var item = ScanItem.make(
                url: url,
                category: .cache,
                size: fingerprint.size,
                fingerprint: fingerprint,
                location: PathDisplay.short(root.path),
                detail: meta.detail,
                bundleID: meta.bundleID,
                appName: meta.displayName,
                scope: .diskCleanup
            )
            item.name = meta.displayName
            items.append(item)
        }
        return items
    }

    // MARK: Developer caches (user-space only)

    private struct CuratedTarget {
        var relativeToHome: String
        var displayName: String
        var detail: String
        var isAppData: Bool = false
        var scanChildren: Bool = false
    }

    private static var developerTargets: [CuratedTarget] {
        [
            CuratedTarget(relativeToHome: "Library/Developer/Xcode/DerivedData", displayName: "Xcode DerivedData", detail: L("Xcode build intermediates and indexes — safe to remove; rebuilt on next build."), scanChildren: true),
            CuratedTarget(relativeToHome: "Library/Developer/Xcode/Archives", displayName: "Xcode Archives", detail: L("Archived app builds and dSYMs — review carefully before removing."), isAppData: true, scanChildren: true),
            CuratedTarget(relativeToHome: "Library/Developer/Xcode/iOS DeviceSupport", displayName: "iOS DeviceSupport", detail: L("Debug symbols for previously connected iOS devices — Xcode re-downloads if needed."), scanChildren: true),
            CuratedTarget(relativeToHome: "Library/Developer/CoreSimulator/Caches", displayName: "CoreSimulator Caches", detail: L("Simulator runtime and dyld caches — regenerated automatically.")),
            CuratedTarget(relativeToHome: "Library/Caches/Homebrew", displayName: "Homebrew Downloads", detail: L("Cached Homebrew bottles and archives — safe to clear anytime.")),
            CuratedTarget(relativeToHome: ".npm/_cacache", displayName: "npm Cache", detail: L("Cached npm package tarballs — re-downloaded on demand.")),
            CuratedTarget(relativeToHome: ".pnpm-store", displayName: "pnpm Store", detail: L("Content-addressable pnpm package cache — re-downloaded on install.")),
            CuratedTarget(relativeToHome: ".yarn/cache", displayName: "Yarn Cache", detail: L("Cached Yarn packages — safe to remove.")),
            CuratedTarget(relativeToHome: ".cargo/registry/cache", displayName: "Cargo Registry Cache", detail: L("Downloaded Rust crate archives — re-fetched automatically by Cargo.")),
            CuratedTarget(relativeToHome: ".gradle/caches", displayName: "Gradle Caches", detail: L("Downloaded JVM/Android dependencies and build caches — rebuilt on next Gradle build.")),
            CuratedTarget(relativeToHome: ".m2/repository", displayName: "Maven Local Repository", detail: L("Cached Maven artifacts — re-downloaded on build.")),
            CuratedTarget(relativeToHome: ".cache/pip", displayName: "pip Cache", detail: L("Cached Python wheels and packages — safe to clear.")),
            CuratedTarget(relativeToHome: ".cache/uv", displayName: "uv Cache", detail: L("Cached Python wheels managed by uv — rebuilt on demand.")),
            CuratedTarget(relativeToHome: ".cocoapods/repos", displayName: "CocoaPods Specs Cache", detail: L("Local CocoaPods spec repository cache — re-fetched by pod install.")),
        ]
    }

    static func scanDeveloperCaches(
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        scanCuratedTargets(developerTargets, category: .developerCache, ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
    }

    // MARK: AI & local models (user-space only)

    private static var aiTargets: [CuratedTarget] {
        [
            CuratedTarget(relativeToHome: ".cache/huggingface/hub", displayName: "HuggingFace Models Cache", detail: L("Cached local AI models and datasets — large re-download if removed."), isAppData: true, scanChildren: true),
            CuratedTarget(relativeToHome: ".ollama/models", displayName: "Ollama Local Models", detail: L("Local LLM weights downloaded by Ollama — review carefully; re-downloading takes time."), isAppData: true),
            CuratedTarget(relativeToHome: ".lmstudio/models", displayName: "LM Studio Models", detail: L("Local GGUF/MLX models stored by LM Studio — review carefully before trashing."), isAppData: true, scanChildren: true),
            CuratedTarget(relativeToHome: ".cache/lm-studio", displayName: "LM Studio Cache", detail: L("Temporary cache files created by LM Studio — safe to clear.")),
            CuratedTarget(relativeToHome: ".claude/debug", displayName: "Claude Code Debug Logs", detail: L("Debug logs from Claude Code CLI sessions — safe to remove.")),
            CuratedTarget(relativeToHome: ".claude/file-history", displayName: "Claude Code File Snapshots", detail: L("Historical file snapshots from past Claude Code sessions — review before removing."), isAppData: true),
            CuratedTarget(relativeToHome: ".codex/log", displayName: "Codex Logs", detail: L("Diagnostic logs written by Codex CLI — safe to clear.")),
        ]
    }

    static func scanAIData(
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        scanCuratedTargets(aiTargets, category: .aiData, ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
    }

    private static func scanCuratedTargets(
        _ targets: [CuratedTarget],
        category: ItemCategory,
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        var items: [ScanItem] = []
        let fm = FileManager.default
        for target in targets {
            if cancelled() { break }
            let url = AppPaths.home.appendingPathComponent(target.relativeToHome)
            guard fm.fileExists(atPath: url.path) else { continue }
            if FileSafety.isSymbolicLink(url) {
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("Symbolic links"), category: category))
                continue
            }
            if blocksIgnored(url, ignoreList) {
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: category))
                continue
            }
            if target.scanChildren && FileSafety.isDirectory(url) {
                let children = listChildren(of: url, category: category, skipped: &skipped)
                for child in children {
                    if cancelled() { break }
                    if child.lastPathComponent.hasPrefix(".") { continue }
                    if FileSafety.isSymbolicLink(child) { continue }
                    if blocksIgnored(child, ignoreList) {
                        skipped.append(SkippedItem(path: PathDisplay.short(child.path), reason: L("This folder is on the ignore list."), category: category))
                        continue
                    }
                    guard let fp = FileSafety.fingerprint(of: child), fp.size > 0 else { continue }
                    var item = ScanItem.make(
                        url: child,
                        category: category,
                        size: fp.size,
                        fingerprint: fp,
                        location: PathDisplay.short(url.path),
                        detail: target.detail,
                        isAppData: target.isAppData,
                        scope: .diskCleanup
                    )
                    item.name = "\(target.displayName) — \(child.lastPathComponent)"
                    items.append(item)
                }
            } else {
                guard let fp = FileSafety.fingerprint(of: url), fp.size > 0 else { continue }
                var item = ScanItem.make(
                    url: url,
                    category: category,
                    size: fp.size,
                    fingerprint: fp,
                    location: PathDisplay.short(url.deletingLastPathComponent().path),
                    detail: target.detail,
                    isAppData: target.isAppData,
                    scope: .diskCleanup
                )
                item.name = target.displayName
                items.append(item)
            }
        }
        return items
    }

    // MARK: Old installers (.dmg / .pkg / .mpkg / .xip in Downloads & Desktop)

    static func scanOldInstallers(
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "xip"]
        let roots = [
            AppPaths.home.appendingPathComponent("Downloads", isDirectory: true),
            AppPaths.home.appendingPathComponent("Desktop", isDirectory: true)
        ]
        var items: [ScanItem] = []
        for root in roots where FileManager.default.fileExists(atPath: root.path) {
            for url in listChildren(of: root, category: .oldInstaller, skipped: &skipped) {
                if cancelled() { break }
                let ext = url.pathExtension.lowercased()
                guard installerExtensions.contains(ext) else { continue }
                if FileSafety.isSymbolicLink(url) { continue }
                if blocksIgnored(url, ignoreList) {
                    skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .oldInstaller))
                    continue
                }
                guard FileSafety.isOlderThan(url, days: installerAgeDays),
                      let fp = FileSafety.fingerprint(of: url), fp.size > 0 else { continue }
                let ageText = fp.modified.map { Fmt.relativeDay($0) } ?? L("Older than %d days", Int(installerAgeDays))
                items.append(ScanItem.make(
                    url: url,
                    category: .oldInstaller,
                    size: fp.size,
                    fingerprint: fp,
                    location: PathDisplay.short(root.path),
                    detail: L("Installer archive (%@) — usually safe to Trash once the app is installed.", ageText),
                    scope: .diskCleanup
                ))
            }
        }
        return items
    }

    // MARK: Logs

    static func scanLogs(
        ignoreList: [String],
        skipped: inout [SkippedItem],
        notes: inout [String],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        let root = AppPaths.logs
        var items: [ScanItem] = []
        var permissionSkips: [SkippedItem] = []
        var truncated = false
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey, .totalFileAllocatedSizeKey],
            options: [],
            errorHandler: { url, error in
                guard !FileSafety.isMissingFileError(error) else { return true }
                permissionSkips.append(SkippedItem(
                    path: PathDisplay.short(url.path),
                    reason: permissionReason(error),
                    category: .logs,
                    unreadable: FileSafety.isPermissionError(error)
                ))
                return true
            }
        ) else { return [] }

        let diagnosticReportsPath = AppPaths.diagnosticReports.standardizedFileURL.path
        for case let url as URL in enumerator {
            if cancelled() { break }
            if items.count >= maxLogItems {
                truncated = true
                break
            }
            if FileSafety.isInside(url.standardizedFileURL.path, root: diagnosticReportsPath) {
                enumerator.skipDescendants()
                continue
            }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey, .totalFileAllocatedSizeKey])
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values?.isDirectory == true {
                if isIgnored(url, ignoreList) {
                    enumerator.skipDescendants()
                    skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .logs))
                    continue
                }
                if url.lastPathComponent.hasSuffix(".app") { enumerator.skipDescendants() }
                continue
            }
            guard let modified = values?.contentModificationDate,
                  Date().timeIntervalSince(modified) > logAgeDays * 86_400 else { continue }
            if isIgnored(url, ignoreList) {
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .logs))
                continue
            }
            let size = Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
            let fingerprint = FileFingerprint(size: Int64(values?.fileSize ?? 0), modified: modified, isDirectory: false)
            items.append(ScanItem.make(
                url: url,
                category: .logs,
                size: size,
                fingerprint: fingerprint,
                location: PathDisplay.short(url.deletingLastPathComponent().path),
                detail: L("Older than 7 days"),
                scope: .diskCleanup
            ))
        }
        if truncated {
            notes.append(L("Log scan capped at %d old files. Clean or ignore older log folders to review more.", maxLogItems))
        }
        skipped.append(contentsOf: permissionSkips)
        return items
    }

    // Backwards-compatible overload used by SelfTest
    static func scanLogs(
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        var unusedNotes: [String] = []
        return scanLogs(ignoreList: ignoreList, skipped: &skipped, notes: &unusedNotes, cancelled: cancelled)
    }

    // MARK: Crash reports

    static func scanCrashReports(
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        var items: [ScanItem] = []
        let roots = [AppPaths.diagnosticReports, AppPaths.crashReporter]
        for root in roots {
            for url in listChildren(of: root, category: .crashReports, skipped: &skipped) {
                if cancelled() { break }
                if blocksIgnored(url, ignoreList) {
                    skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .crashReports))
                    continue
                }
                if FileSafety.isSymbolicLink(url) {
                    skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("Symbolic links"), category: .crashReports))
                    continue
                }
                guard FileSafety.isOlderThan(url, days: crashAgeDays),
                      let fingerprint = FileSafety.fingerprint(of: url), fingerprint.size > 0 else { continue }
                items.append(ScanItem.make(
                    url: url,
                    category: .crashReports,
                    size: fingerprint.size,
                    fingerprint: fingerprint,
                    location: PathDisplay.short(root.path),
                    detail: L("Older than %d days", Int(crashAgeDays)),
                    scope: .diskCleanup
                ))
            }
        }
        return items
    }

    // MARK: Temporary files

    static func scanTemporary(
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        var items: [ScanItem] = []
        let temporaryRoots = [AppPaths.temporaryItems, AppPaths.tmpDirectory]
        let interestingExtensions: Set<String> = ["tmp", "temp", "partial", "crdownload", "download"]
        for root in temporaryRoots {
            for url in listChildren(of: root, category: .temporary, skipped: &skipped) {
                if cancelled() { break }
                let name = url.lastPathComponent
                if name.hasPrefix("purr-") { continue }
                if blocksIgnored(url, ignoreList) {
                    skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .temporary))
                    continue
                }
                if FileSafety.isSymbolicLink(url) {
                    skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("Symbolic links"), category: .temporary))
                    continue
                }
                let ext = url.pathExtension.lowercased()
                let isRecognised = root == AppPaths.temporaryItems || interestingExtensions.contains(ext)
                guard isRecognised, FileSafety.isOlderThan(url, days: temporaryAgeDays) else { continue }
                guard let fingerprint = FileSafety.fingerprint(of: url), fingerprint.size > 0 else { continue }
                items.append(ScanItem.make(
                    url: url,
                    category: .temporary,
                    size: fingerprint.size,
                    fingerprint: fingerprint,
                    location: PathDisplay.short(root.path),
                    detail: L("Older than %d days", Int(temporaryAgeDays)),
                    scope: .diskCleanup
                ))
            }
        }
        return items
    }

    // MARK: Trash

    static func scanTrash(
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        scanTrash(at: AppPaths.trash, ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
    }

    static func scanTrash(
        at root: URL,
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        var items: [ScanItem] = []
        for url in listChildren(of: root, category: .trash, skipped: &skipped) {
            if cancelled() { break }
            if blocksIgnored(url, ignoreList) {
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .trash))
                continue
            }
            if FileSafety.isSymbolicLink(url) {
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("Symbolic links"), category: .trash))
                continue
            }
            guard let fingerprint = FileSafety.fingerprint(of: url) else { continue }
            items.append(ScanItem.make(
                url: url,
                category: .trash,
                size: fingerprint.size,
                fingerprint: fingerprint,
                location: PathDisplay.short(root.path),
                detail: L("Emptying the Trash is its own confirmed action and is never part of routine cleanup."),
                scope: .trash
            ))
        }
        return items
    }

    // MARK: External drives

    static func scanExternal(
        volume: URL,
        ignoreList: [String],
        items: inout [ScanItem],
        skipped: inout [SkippedItem],
        notes: inout [String],
        progress: @escaping @Sendable (ScanProgress) -> Void,
        cancelled: @escaping @Sendable () -> Bool
    ) {
        progress(ScanProgress(fraction: 0.15, message: L("Scanning external drive…")))
        let trashes = volume.appendingPathComponent(".Trashes/\(getuid())", isDirectory: true)
        var trashItems: [ScanItem] = []
        if FileManager.default.fileExists(atPath: trashes.path) {
            trashItems = scanTrash(at: trashes, ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
            for index in trashItems.indices {
                trashItems[index].id = "external-trash|\(trashItems[index].path)"
                trashItems[index].category = .trash
                trashItems[index].scope = .trash
                trashItems[index].isExternal = true
            }
        }
        items += trashItems

        progress(ScanProgress(fraction: 0.55, message: L("Scanning %@…", L("Temporary files"))))
        let temporary = volume.appendingPathComponent(".TemporaryItems", isDirectory: true)
        if FileManager.default.fileExists(atPath: temporary.path) {
            var tempSkipped: [SkippedItem] = []
            var tempItems = scanTemporary(at: temporary, ignoreList: ignoreList, skipped: &tempSkipped, cancelled: cancelled)
            for index in tempItems.indices {
                tempItems[index].id = "external-temp|\(tempItems[index].path)"
                tempItems[index].isExternal = true
            }
            items += tempItems
            skipped += tempSkipped
        }
        notes.append(L("Items on an external drive are never selected automatically. Review the volume, Trash and temporary files before cleaning."))
        notes.append(L("External volume details"))
    }

    static func scanTemporary(
        at root: URL,
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        var items: [ScanItem] = []
        for url in listChildren(of: root, category: .temporary, skipped: &skipped) {
            if cancelled() { break }
            if blocksIgnored(url, ignoreList) {
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .temporary))
                continue
            }
            if FileSafety.isSymbolicLink(url) { skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("Symbolic links"), category: .temporary)); continue }
            guard FileSafety.isOlderThan(url, days: temporaryAgeDays), let fingerprint = FileSafety.fingerprint(of: url), fingerprint.size > 0 else { continue }
            items.append(ScanItem.make(
                url: url,
                category: .temporary,
                size: fingerprint.size,
                fingerprint: fingerprint,
                location: PathDisplay.short(root.path),
                detail: L("Older than %d days", Int(temporaryAgeDays)),
                scope: .diskCleanup
            ))
        }
        return items
    }

    // MARK: Large files

    static func scanLargeFiles(
        root: URL,
        minimumSize: Int64,
        ignoreList: [String],
        options: LargeFileOptions = LargeFileOptions(),
        progress: @escaping @Sendable (ScanProgress) -> Void,
        cancelled: @escaping @Sendable () -> Bool
    ) -> ScanReport {
        let started = Date()
        var items: [ScanItem] = []
        var skipped: [SkippedItem] = []
        var permissionSkips: [SkippedItem] = []
        var notes: [String] = [L("Large files in %@", root.lastPathComponent)]
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey,
            .fileSizeKey, .totalFileAllocatedSizeKey,
            .contentModificationDateKey, .contentAccessDateKey, .nameKey
        ]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { url, error in
                guard !FileSafety.isMissingFileError(error) else { return true }
                permissionSkips.append(SkippedItem(
                    path: PathDisplay.short(url.path),
                    reason: permissionReason(error),
                    category: .largeFile,
                    unreadable: FileSafety.isPermissionError(error)
                ))
                return true
            }
        ) else {
            return ScanReport(scannedAt: Date(), items: [], skipped: [], notes: [L("No large files found in this folder.")], duration: 0)
        }

        let libraryPath = AppPaths.library.standardizedFileURL.path
        let now = Date()
        let maxEntries = 250_000
        var seen = 0
        var entryCapReached = false

        for case let url as URL in enumerator {
            if cancelled() { break }
            seen += 1
            if seen > maxEntries {
                entryCapReached = true
                break
            }
            if seen % 500 == 0 {
                progress(ScanProgress(fraction: min(0.9, Double(seen) / Double(maxEntries)), message: L("Scanning %@…", root.lastPathComponent)))
            }
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("Symbolic links"), category: .largeFile))
                continue
            }
            if values?.isDirectory == true {
                if isIgnored(url, ignoreList) {
                    enumerator.skipDescendants()
                    skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .largeFile))
                    continue
                }
                let name = url.lastPathComponent
                let protected: Set<String> = [".Trashes", ".Spotlight-V100", ".fseventsd", ".DocumentRevisions-V100", ".TemporaryItems", "Backups.backupdb"]
                if name.hasSuffix(".app") || name.hasSuffix(".bundle") || name.hasSuffix(".framework") || name.hasSuffix(".photoslibrary") || name.hasSuffix(".musiclibrary") {
                    enumerator.skipDescendants()
                    skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("App resources"), category: .largeFile))
                    continue
                }
                let stdPath = url.standardizedFileURL.path
                let isLibraryRoot = stdPath == libraryPath
                if protected.contains(name) || (isLibraryRoot && !options.includeLibrary) {
                    enumerator.skipDescendants()
                    skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("System files are out of scope"), category: .largeFile))
                    continue
                }
                // Even when ~/Library is enabled, never descend into protected user data (Keychains, Mail, Messages, etc.).
                if options.includeLibrary && FileSafety.isInside(stdPath, root: libraryPath) && !FileSafety.isPathAllowed(url, scope: .permanentDelete) {
                    enumerator.skipDescendants()
                    skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This location is protected"), category: .largeFile))
                    continue
                }
                continue
            }
            guard values?.isRegularFile == true else { continue }
            let size = Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
            guard size >= minimumSize else { continue }
            if options.fileType != .all && LargeFileType.classify(extension: url.pathExtension) != options.fileType {
                continue
            }
            let effectiveDate = values?.contentAccessDate ?? values?.contentModificationDate
            if let minDays = options.ageFilter.minimumAgeDays {
                guard let effectiveDate, now.timeIntervalSince(effectiveDate) >= minDays * 86_400 else { continue }
            }
            if isIgnored(url, ignoreList) {
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .largeFile))
                continue
            }
            let fp = FileFingerprint(size: Int64(values?.fileSize ?? 0), modified: values?.contentModificationDate, isDirectory: false)
            let typeLabel = LargeFileType.classify(extension: url.pathExtension).title
            let ageDetail = effectiveDate.map { "\(typeLabel) · \(Fmt.relativeDay($0, now: now))" } ?? typeLabel
            items.append(ScanItem.make(
                url: url,
                category: .largeFile,
                size: size,
                fingerprint: fp,
                location: PathDisplay.short(url.deletingLastPathComponent().path),
                detail: ageDetail,
                scope: .diskCleanup
            ))
        }
        skipped.append(contentsOf: permissionSkips)

        // Sort BEFORE applying maxResults so the user always sees the true top N.
        switch options.sort {
        case .largest:
            items.sort { $0.size > $1.size }
        case .oldest:
            items.sort { ($0.fingerprint.modified ?? .distantFuture) < ($1.fingerprint.modified ?? .distantFuture) }
        case .newest:
            items.sort { ($0.fingerprint.modified ?? .distantPast) > ($1.fingerprint.modified ?? .distantPast) }
        case .name:
            items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }

        let totalMatches = items.count
        if totalMatches > options.maxResults {
            items = Array(items.prefix(options.maxResults))
            notes.append(L("Showing the top %d of %d matching large files.", options.maxResults, totalMatches))
        }
        if entryCapReached {
            notes.append(L("Stopped scanning after %d entries for speed. Narrow to a subfolder for complete results.", maxEntries))
        }
        progress(ScanProgress(fraction: 0.95, message: L("Preparing…")))
        return ScanReport(scannedAt: Date(), items: items, skipped: skipped, notes: notes, duration: Date().timeIntervalSince(started))
    }

    // MARK: Helpers

    static func isIgnored(_ url: URL, _ ignoreList: [String]) -> Bool {
        let path = url.standardizedFileURL.path
        let canonical = FileSafety.canonicalPathPreservingLastComponent(path)
        return ignoreList.contains { ignored in
            let expanded = (ignored as NSString).expandingTildeInPath
            let entry = FileSafety.canonicalPath(expanded)
            return FileSafety.isInsideCaseInsensitive(canonical, root: entry) || FileSafety.isInsideCaseInsensitive(path, root: expanded)
        }
    }

    static func blocksIgnored(_ url: URL, _ ignoreList: [String]) -> Bool {
        if isIgnored(url, ignoreList) { return true }
        guard FileSafety.isDirectory(url) && !FileSafety.isSymbolicLink(url) else { return false }
        let path = url.standardizedFileURL.path
        let canonical = FileSafety.canonicalPathPreservingLastComponent(path)
        return ignoreList.contains { ignored in
            let expanded = (ignored as NSString).expandingTildeInPath
            let entry = FileSafety.canonicalPath(expanded)
            return FileSafety.isInsideCaseInsensitive(entry, root: canonical) || FileSafety.isInsideCaseInsensitive(expanded, root: path)
        }
    }

    static func permissionReason(_ error: Error?) -> String {
        if let error, FileSafety.isPermissionError(error) {
            return L("Permission denied")
        }
        return (error as NSError?)?.localizedDescription ?? L("Permission denied")
    }
}
