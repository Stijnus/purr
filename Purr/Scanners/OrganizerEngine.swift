import Foundation
import CryptoKit

// MARK: - Folder safety & project/bundle protection

enum OrganizerSafety {
    private static let atomicBundleExtensions: Set<String> = [
        "app", "photoslibrary", "musiclibrary", "tvlibrary", "framework", "bundle",
        "kext", "appex", "plugin", "xcodeproj", "xcworkspace", "playground",
        "rtfd", "pages", "numbers", "keynote", "scptd", "fcpbundle", "logicx",
        "band", "vmwarevm", "pvm", "utm", "sparsebundle"
    ]

    private static let projectMarkers: Set<String> = [
        ".git", "Package.swift", "Cargo.toml", "package.json", "pyproject.toml",
        "go.mod", "pom.xml", "build.gradle", "build.gradle.kts", "Podfile",
        "Gemfile", "composer.json", "Makefile", "CMakeLists.txt", ".obsidian"
    ]

    private static let forbiddenSystemRoots: [String] = [
        "/System", "/usr", "/bin", "/sbin", "/etc", "/dev", "/cores",
        "/private/etc", "/private/var/db", "/Library", "/Applications", "/System/Volumes"
    ]

    /// Returns a human-readable refusal reason if `root` is unsafe to organize, or `nil` if allowed.
    static func validateRoot(_ url: URL, ignoreList: [String] = []) -> String? {
        let info = FileSafety.lstatInfo(url)
        guard info.exists else { return L("This folder no longer exists.") }
        if info.isSymlink { return L("Symbolic links cannot be organized directly.") }
        guard info.isDirectory else { return L("Choose a folder rather than a single file.") }

        let rawPath = url.standardizedFileURL.path
        let canon = FileSafety.canonicalPath(rawPath)
        let lower = canon.lowercased()
        let home = FileSafety.canonicalPath(AppPaths.home.path)
        let homeLower = home.lowercased()

        if canon == "/" || lower == "/users" || lower == "/volumes" || lower == "/users/shared" {
            return L("System and top-level volume folders cannot be organized.")
        }
        if lower == homeLower {
            return L("Choose a specific folder such as Downloads or Desktop rather than your entire Home folder.")
        }
        for forbidden in forbiddenSystemRoots {
            if FileSafety.isInsideCaseInsensitive(canon, root: FileSafety.canonicalPath(forbidden)) {
                return L("System and application folders are protected and cannot be organized.")
            }
        }
        let userLibrary = FileSafety.canonicalPath(AppPaths.library.path)
        if FileSafety.isInsideCaseInsensitive(canon, root: userLibrary) {
            return L("~/Library is managed by macOS and apps and cannot be organized.")
        }
        let userApps = FileSafety.canonicalPath(AppPaths.applications.path)
        if FileSafety.isInsideCaseInsensitive(canon, root: userApps) {
            return L("Applications folders cannot be organized.")
        }
        let ownBundle = FileSafety.canonicalPath(Bundle.main.bundleURL.standardizedFileURL.path)
        let ownSupport = FileSafety.canonicalPath(AppPaths.appSupport.path)
        if FileSafety.isInsideCaseInsensitive(canon, root: ownBundle)
            || FileSafety.isInsideCaseInsensitive(ownBundle, root: canon)
            || FileSafety.isInsideCaseInsensitive(canon, root: ownSupport)
            || FileSafety.isInsideCaseInsensitive(ownSupport, root: canon) {
            return L("Purr's own application files are protected.")
        }

        // Must be inside Home, /Volumes, or /Users/Shared.
        let allowedRoots = [home, "/Volumes", "/Users/Shared"].map { FileSafety.canonicalPath($0) }
        guard allowedRoots.contains(where: { FileSafety.isInsideCaseInsensitive(canon, root: $0) }) else {
            return L("Only folders inside your Home directory, /Users/Shared or mounted volumes can be organized.")
        }
        // Refuse an entire volume root like /Volumes/MyDrive — ask user to pick a subfolder.
        if lower.hasPrefix("/volumes/") && canon.split(separator: "/").count <= 2 {
            return L("Choose a subfolder on the external drive rather than the entire drive root.")
        }

        // Refuse if root itself is on the ignore list.
        for ignored in ignoreList {
            let expanded = (ignored as NSString).expandingTildeInPath
            let entry = FileSafety.canonicalPath(expanded)
            if FileSafety.isInsideCaseInsensitive(canon, root: entry) || FileSafety.isInsideCaseInsensitive(rawPath, root: expanded) {
                return L("This folder is on the ignore list.")
            }
        }

        if isAtomicBundle(url) || isInsideAtomicBundle(canon) {
            return L("App bundles, photo libraries and package folders cannot be reorganized.")
        }

        if isInsideGitRepository(canon, home: home) {
            return L("Git repositories are protected so organizing never breaks source code or relative paths.")
        }

        guard FileManager.default.isWritableFile(atPath: canon) else {
            return L("Purr does not have permission to modify files in this folder.")
        }
        return nil
    }

    static func isAtomicBundle(_ url: URL) -> Bool {
        atomicBundleExtensions.contains(url.pathExtension.lowercased())
    }

    static func isInsideAtomicBundle(_ canonicalPath: String) -> Bool {
        let components = canonicalPath.split(separator: "/")
        for segment in components {
            let str = String(segment)
            if let dot = str.lastIndex(of: ".") {
                let ext = String(str[str.index(after: dot)...]).lowercased()
                if atomicBundleExtensions.contains(ext) { return true }
            }
        }
        return false
    }

    static func isProtectedProjectFolder(_ url: URL) -> Bool {
        if isAtomicBundle(url) { return true }
        let fm = FileManager.default
        for marker in projectMarkers {
            if fm.fileExists(atPath: url.appendingPathComponent(marker).path) {
                return true
            }
        }
        if let children = try? fm.contentsOfDirectory(atPath: url.path) {
            for child in children {
                let lower = child.lowercased()
                if lower.hasSuffix(".xcodeproj") || lower.hasSuffix(".xcworkspace") {
                    return true
                }
            }
        }
        return false
    }

    private static func isInsideGitRepository(_ canonicalPath: String, home: String) -> Bool {
        let fm = FileManager.default
        var current = URL(fileURLWithPath: canonicalPath, isDirectory: true)
        let stopPath = home.lowercased()
        var steps = 0
        while steps < 24 {
            steps += 1
            if fm.fileExists(atPath: current.appendingPathComponent(".git").path) {
                return true
            }
            let curPath = current.path.lowercased()
            if curPath == stopPath || curPath == "/" || curPath.isEmpty { break }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        return false
    }

    /// Sanitizes an AI-proposed relative target folder path. Returns nil if invalid or unsafe.
    static func sanitizeTargetFolder(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "." || trimmed == "/" { return "" }
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") || trimmed.contains("\\") || trimmed.contains("\0") {
            return nil
        }
        let rawSegments = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard rawSegments.count <= 4 else { return nil }
        var clean: [String] = []
        for segment in rawSegments {
            let s = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty || s == "." || s == ".." || s.hasPrefix(".") || s.contains(":") || s.contains("\0") {
                return nil
            }
            if s.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
                return nil
            }
            guard s.count <= 80 else { return nil }
            clean.append(s)
        }
        return clean.joined(separator: "/")
    }

    /// Sanitizes an optional AI-proposed filename, preserving the original file extension.
    static func sanitizeFileName(_ raw: String, originalName: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("."),
              !trimmed.contains("/"),
              !trimmed.contains("\\"),
              !trimmed.contains(":"),
              !trimmed.contains("\0"),
              trimmed != ".",
              trimmed != "..",
              trimmed.count <= 160,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }
        let origExt = URL(fileURLWithPath: originalName).pathExtension
        let newExt = URL(fileURLWithPath: trimmed).pathExtension
        if !origExt.isEmpty {
            if newExt.isEmpty {
                return trimmed + "." + origExt
            }
            // Never let an AI silently swap a file's extension to something else.
            if newExt.lowercased() != origExt.lowercased() {
                let stem = URL(fileURLWithPath: trimmed).deletingPathExtension().lastPathComponent
                guard !stem.isEmpty, !stem.hasPrefix(".") else { return nil }
                return stem + "." + origExt
            }
        }
        return trimmed
    }

    static func isIgnored(_ url: URL, ignoreList: [String]) -> Bool {
        let path = url.standardizedFileURL.path
        let canonical = FileSafety.canonicalPathPreservingLastComponent(path)
        for ignored in ignoreList {
            let expanded = (ignored as NSString).expandingTildeInPath
            let entry = FileSafety.canonicalPath(expanded)
            if FileSafety.isInsideCaseInsensitive(canonical, root: entry) || FileSafety.isInsideCaseInsensitive(path, root: expanded) {
                return true
            }
        }
        return false
    }
}

// MARK: - Deterministic Folder Scanner

enum OrganizerScanner {
    static let maxItems = 4_000
    static let maxHashBytes: Int64 = 256 * 1_000_000

    private static let documentExtensions: Set<String> = [
        "pdf", "doc", "docx", "pages", "txt", "md", "markdown", "rtf", "odt",
        "csv", "tsv", "xls", "xlsx", "numbers", "ppt", "pptx", "key", "epub", "tex"
    ]
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "tiff", "tif",
        "bmp", "svg", "raw", "dng", "cr2", "nef", "arw", "avif", "icns", "ico"
    ]
    private static let installerExtensions: Set<String> = [
        "dmg", "pkg", "mpkg", "iso", "xip"
    ]
    private static let archiveExtensions: Set<String> = [
        "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst", "lz4", "cab"
    ]
    private static let mediaExtensions: Set<String> = [
        "mp4", "mov", "mkv", "webm", "avi", "m4v", "wmv", "flv",
        "mp3", "m4a", "wav", "flac", "aac", "ogg", "opus", "aiff", "mid", "midi"
    ]
    private static let codeExtensions: Set<String> = [
        "swift", "py", "js", "mjs", "cjs", "ts", "tsx", "jsx", "json", "jsonl",
        "yaml", "yml", "toml", "xml", "plist", "sql", "sh", "zsh", "bash",
        "html", "htm", "css", "scss", "rs", "go", "c", "cc", "cpp", "h", "hpp",
        "java", "kt", "rb", "php", "r", "ipynb", "env", "ini", "conf", "log"
    ]
    private static let designExtensions: Set<String> = [
        "ttf", "otf", "woff", "woff2", "fig", "sketch", "psd", "ai", "eps",
        "xd", "indd", "afdesign", "afphoto", "blend", "obj", "stl", "usdz", "glb"
    ]

    static func classify(url: URL, name: String, ext: String) -> OrganizerFileKind {
        let lowerExt = ext.lowercased()
        let lowerName = name.lowercased()

        if isScreenshot(url: url, lowerName: lowerName, lowerExt: lowerExt) {
            return .screenshot
        }
        if installerExtensions.contains(lowerExt) { return .installer }
        if archiveExtensions.contains(lowerExt) { return .archive }
        if documentExtensions.contains(lowerExt) { return .document }
        if imageExtensions.contains(lowerExt) { return .image }
        if mediaExtensions.contains(lowerExt) { return .media }
        if codeExtensions.contains(lowerExt) { return .code }
        if designExtensions.contains(lowerExt) { return .design }
        return .other
    }

    private static func isScreenshot(url: URL, lowerName: String, lowerExt: String) -> Bool {
        let imageOrVideo = imageExtensions.contains(lowerExt) || lowerExt == "mov" || lowerExt == "mp4"
        guard imageOrVideo else { return false }
        let prefixes = [
            "screenshot ", "screen shot ", "schermafbeelding ",
            "screen recording ", "schermopname ", "cleanshot "
        ]
        if prefixes.contains(where: { lowerName.hasPrefix($0) }) {
            return true
        }
        // Check macOS screencapture Spotlight extended attribute when present.
        let attrName = "com.apple.metadata:kMDItemIsScreenCapture"
        let size = url.withUnsafeFileSystemRepresentation { path -> ssize_t in
            guard let path else { return -1 }
            return getxattr(path, attrName, nil, 0, 0, XATTR_NOFOLLOW)
        }
        return size > 0
    }

    static func scan(
        root: URL,
        includeSubfolders: Bool,
        ignoreList: [String],
        progress: @escaping @Sendable (ScanProgress) -> Void,
        cancelled: @escaping @Sendable () -> Bool
    ) -> OrganizerScanSnapshot? {
        let started = Date()
        let rootStd = root.standardizedFileURL
        let rootCanon = FileSafety.canonicalPath(rootStd.path)
        var items: [OrganizerItem] = []
        var existingSubfolders: [String] = []
        var skipped: [SkippedItem] = []
        var truncated = false
        var nextID = 1

        func relativePath(for url: URL) -> String? {
            let canon = FileSafety.canonicalPathPreservingLastComponent(url.standardizedFileURL.path)
            guard FileSafety.isInsideCaseInsensitive(canon, root: rootCanon),
                  canon.count > rootCanon.count else { return nil }
            let prefixLen = rootCanon.hasSuffix("/") ? rootCanon.count : rootCanon.count + 1
            return String(canon.dropFirst(prefixLen))
        }

        func walk(_ dir: URL, depth: Int) {
            if cancelled() { return }
            let childrenResult = FileSafety.childrenReportingErrors(of: dir)
            let children: [URL]
            switch childrenResult {
            case .success(let list):
                children = list.sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
            case .failure(let error):
                if !FileSafety.isMissingFileError(error) {
                    skipped.append(SkippedItem(
                        path: PathDisplay.short(dir.path),
                        reason: FileSafety.isPermissionError(error) ? L("Permission denied") : error.localizedDescription,
                        category: .largeFile,
                        unreadable: FileSafety.isPermissionError(error)
                    ))
                }
                return
            }

            for child in children {
                if cancelled() { return }
                if items.count >= maxItems {
                    truncated = true
                    return
                }
                let name = child.lastPathComponent
                if name.hasPrefix(".") {
                    continue
                }
                if OrganizerSafety.isIgnored(child, ignoreList: ignoreList) {
                    skipped.append(SkippedItem(
                        path: PathDisplay.short(child.path),
                        reason: L("This folder is on the ignore list."),
                        category: .largeFile
                    ))
                    continue
                }
                let info = FileSafety.lstatInfo(child)
                guard info.exists else { continue }
                if info.isSymlink {
                    skipped.append(SkippedItem(
                        path: PathDisplay.short(child.path),
                        reason: L("Symbolic links are left untouched."),
                        category: .largeFile
                    ))
                    continue
                }
                guard let rel = relativePath(for: child) else { continue }

                if info.isDirectory {
                    if depth == 0 {
                        existingSubfolders.append(name)
                    }
                    if OrganizerSafety.isProtectedProjectFolder(child) {
                        skipped.append(SkippedItem(
                            path: PathDisplay.short(child.path),
                            reason: L("Protected app bundle or code project — kept intact."),
                            category: .largeFile
                        ))
                        continue
                    }
                    if includeSubfolders && depth < 1 {
                        walk(child, depth: depth + 1)
                    }
                    continue
                }

                let vals = try? child.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey, .fileSizeKey, .totalFileAllocatedSizeKey])
                let ext = child.pathExtension
                let kind = classify(url: child, name: name, ext: ext)
                let fp = FileFingerprint(size: info.size, modified: info.modified, isDirectory: false, childCount: nil)
                let item = OrganizerItem(
                    id: nextID,
                    url: child,
                    relativePath: rel,
                    name: name,
                    fileExtension: ext.lowercased(),
                    size: info.size,
                    modifiedAt: vals?.contentModificationDate ?? info.modified,
                    createdAt: vals?.creationDate,
                    kind: kind,
                    fingerprint: fp
                )
                nextID += 1
                items.append(item)
                if items.count % 100 == 0 {
                    progress(ScanProgress(fraction: min(0.65, 0.1 + Double(items.count) / 1000.0 * 0.5), message: L("Scanning %@…", name)))
                }
            }
        }

        walk(rootStd, depth: 0)
        if cancelled() { return nil }

        // Hash only files that share an exact byte size (and are non-empty, <= 256 MB)
        // so duplicate detection is both fast and exact.
        progress(ScanProgress(fraction: 0.72, message: L("Checking for exact duplicates…")))
        let bySize = Dictionary(grouping: items.indices.filter { items[$0].size > 0 && items[$0].size <= maxHashBytes }) {
            items[$0].size
        }
        let candidateIndices = bySize.values.filter { $0.count >= 2 }.flatMap { $0 }
        var hashedCount = 0
        for idx in candidateIndices {
            if cancelled() { return nil }
            items[idx].contentHash = sha256Hex(of: items[idx].url)
            hashedCount += 1
            if hashedCount % 25 == 0 {
                let frac = 0.72 + (Double(hashedCount) / Double(max(1, candidateIndices.count))) * 0.24
                progress(ScanProgress(fraction: min(0.97, frac), message: L("Checking for exact duplicates…")))
            }
        }

        let hashGroups = Dictionary(grouping: items.compactMap { item -> String? in item.contentHash }) { $0 }
        let duplicateGroups = hashGroups.values.filter { $0.count >= 2 }.count

        return OrganizerScanSnapshot(
            rootURL: rootStd,
            scannedAt: Date(),
            includeSubfolders: includeSubfolders,
            items: items,
            existingSubfolders: existingSubfolders.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending },
            skipped: skipped,
            duplicateGroupCount: duplicateGroups,
            truncated: truncated,
            duration: Date().timeIntervalSince(started)
        )
    }

    static func sha256Hex(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try? handle.read(upToCount: 1_048_576)
            guard let data = chunk, !data.isEmpty else { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Layer 1: Deterministic Offline Rule Planner

enum OrganizerOfflinePlanner {
    private static let yearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy"
        return f
    }()

    private static let yearMonthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM"
        return f
    }()

    static func buildPlan(
        from snapshot: OrganizerScanSnapshot,
        options: OfflineRuleOptions,
        now: Date = Date()
    ) -> OrganizerPlan {
        let root = snapshot.rootURL
        let existingLower = existingRelativePaths(in: snapshot)
        var reservedLower = existingLower

        // Identify exact duplicate keepers: per SHA-256 hash, keep the earliest modified
        // (tie-broken by shortest name, then lexical path) as the primary copy.
        var primaryIDByHash: [String: Int] = [:]
        var duplicateOfName: [Int: String] = [:]
        let groupedByHash = Dictionary(grouping: snapshot.items.filter { $0.contentHash != nil }) { $0.contentHash! }
        for (hash, group) in groupedByHash where group.count >= 2 {
            let sorted = group.sorted { a, b in
                let da = a.modifiedAt ?? .distantFuture
                let db = b.modifiedAt ?? .distantFuture
                if abs(da.timeIntervalSince(db)) > 1 { return da < db }
                if a.name.count != b.name.count { return a.name.count < b.name.count }
                return a.relativePath.localizedCaseInsensitiveCompare(b.relativePath) == .orderedAscending
            }
            if let keeper = sorted.first {
                primaryIDByHash[hash] = keeper.id
                for dup in sorted.dropFirst() {
                    duplicateOfName[dup.id] = keeper.name
                }
            }
        }

        var operations: [OrganizerOperation] = []
        var unchanged = 0

        for item in snapshot.items {
            if options.leaveRecentToday,
               let mod = item.modifiedAt,
               now.timeIntervalSince(mod) < 86_400 {
                unchanged += 1
                continue
            }

            let isDuplicate = duplicateOfName[item.id] != nil
            var targetFolder: String?
            var reason: String = ""
            var badge: OrganizerPlanSource = .offlineRule

            if isDuplicate && (options.strategy == .duplicatesOnly || options.isolateDuplicates) {
                targetFolder = "Duplicates"
                let keeper = duplicateOfName[item.id] ?? ""
                reason = keeper.isEmpty
                    ? L("Exact byte-identical duplicate (SHA-256)")
                    : L("Exact duplicate of %@", keeper)
                badge = .duplicate
            } else {
                switch options.strategy {
                case .duplicatesOnly:
                    unchanged += 1
                    continue
                case .tidyDownloads:
                    if item.kind == .other && options.leaveUnknownInPlace {
                        unchanged += 1
                        continue
                    }
                    var folder = item.kind.folderName
                    if options.groupByYearMonth, let mod = item.modifiedAt {
                        folder += "/" + yearMonthFormatter.string(from: mod)
                    }
                    targetFolder = folder
                    reason = L("Grouped under %@", item.kind.title)
                case .byType:
                    if item.kind == .other && options.leaveUnknownInPlace {
                        unchanged += 1
                        continue
                    }
                    var folder = item.kind.folderName
                    if options.groupByYearMonth, let mod = item.modifiedAt {
                        folder += "/" + yearMonthFormatter.string(from: mod)
                    }
                    targetFolder = folder
                    reason = options.groupByYearMonth
                        ? L("Sorted by type (%@) and month", item.kind.title)
                        : L("Sorted by file type (%@)", item.kind.title)
                case .byDate:
                    let date = item.modifiedAt ?? item.createdAt ?? now
                    let year = yearFormatter.string(from: date)
                    let ym = yearMonthFormatter.string(from: date)
                    targetFolder = "\(year)/\(ym)"
                    reason = L("Grouped by modification date (%@)", ym)
                }
            }

            guard let folderRel = targetFolder else {
                unchanged += 1
                continue
            }

            // Already inside the exact destination folder? Leave unchanged.
            let currentParent = URL(fileURLWithPath: item.relativePath).deletingLastPathComponent().path
            let normalizedCurrentParent = currentParent == "." || currentParent == "/" ? "" : currentParent
            if normalizedCurrentParent.lowercased() == folderRel.lowercased() {
                unchanged += 1
                continue
            }

            let targetName = resolveUniqueName(
                desiredName: item.name,
                targetFolder: folderRel,
                root: root,
                reservedLower: &reservedLower,
                sourceRelativeLower: item.relativePath.lowercased()
            )
            let destRel = folderRel.isEmpty ? targetName : "\(folderRel)/\(targetName)"
            if destRel.lowercased() == item.relativePath.lowercased() {
                unchanged += 1
                continue
            }
            let destURL = root.appendingPathComponent(destRel)
            operations.append(OrganizerOperation(
                id: "\(item.id)|\(destRel)",
                itemID: item.id,
                sourceURL: item.url,
                sourceRelativePath: item.relativePath,
                destinationURL: destURL,
                destinationRelativePath: destRel,
                targetFolderRelative: folderRel,
                originalName: item.name,
                targetName: targetName,
                size: item.size,
                kind: item.kind,
                fingerprint: item.fingerprint,
                reason: reason,
                sourceBadge: badge
            ))
        }

        let newFolders = computeNewFolders(for: operations, root: root)
        let summary: String
        if operations.isEmpty {
            summary = L("Everything already matches the %@ rules.", options.strategy.title)
        } else {
            summary = L("%d files ready to organize into %d folders using %@.",
                        operations.count,
                        Set(operations.map(\.targetFolderRelative)).count,
                        options.strategy.title)
        }

        return OrganizerPlan(
            rootURL: root,
            generatedAt: now,
            sourceLabel: L("Offline · %@", options.strategy.title),
            isAIGenerated: false,
            summary: summary,
            operations: operations,
            unchangedCount: unchanged,
            newFolders: newFolders
        )
    }

    static func existingRelativePaths(in snapshot: OrganizerScanSnapshot) -> Set<String> {
        Set(snapshot.items.map { $0.relativePath.lowercased() })
    }

    static func resolveUniqueName(
        desiredName: String,
        targetFolder: String,
        root: URL,
        reservedLower: inout Set<String>,
        sourceRelativeLower: String
    ) -> String {
        let fm = FileManager.default
        func candidateRel(_ name: String) -> String {
            targetFolder.isEmpty ? name : "\(targetFolder)/\(name)"
        }
        func isTaken(_ name: String) -> Bool {
            let rel = candidateRel(name)
            let lower = rel.lowercased()
            if lower == sourceRelativeLower { return false }
            if reservedLower.contains(lower) { return true }
            return fm.fileExists(atPath: root.appendingPathComponent(rel).path)
        }

        if !isTaken(desiredName) {
            reservedLower.insert(candidateRel(desiredName).lowercased())
            return desiredName
        }

        let url = URL(fileURLWithPath: desiredName)
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        for counter in 2...999 {
            let candidate = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            if !isTaken(candidate) {
                reservedLower.insert(candidateRel(candidate).lowercased())
                return candidate
            }
        }
        let fallback = ext.isEmpty ? "\(stem)-\(UUID().uuidString.prefix(6))" : "\(stem)-\(UUID().uuidString.prefix(6)).\(ext)"
        reservedLower.insert(candidateRel(fallback).lowercased())
        return fallback
    }

    static func computeNewFolders(for operations: [OrganizerOperation], root: URL) -> [String] {
        let fm = FileManager.default
        let folders = Set(operations.map(\.targetFolderRelative).filter { !$0.isEmpty })
        return folders.filter { !fm.fileExists(atPath: root.appendingPathComponent($0).path) }.sorted()
    }
}

// MARK: - Layer 2: Opt-in AI Structure Planner (Metadata-only + Strict Swift Validator)

enum OrganizerAIPlanner {
    static let maxItemsPerRequest = 350

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let systemPrompt = """
    You are a calm, conservative macOS file organization assistant inside Purr.
    You receive ONLY file metadata (numeric id, relative path, extension, byte size, date, rough kind) — never file contents.

    Your job is to propose a clean, intuitive subfolder structure inside the user's chosen folder.
    Rules you MUST obey:
    1. Return ONLY valid JSON matching this exact schema:
       {
         "summary": "One short plain sentence describing the proposed structure.",
         "operations": [
           {
             "id": 1,
             "targetFolder": "Documents/Invoices",
             "newName": null,
             "reason": "Short 4-10 word explanation",
             "confidence": "high"
           }
         ]
       }
    2. Reference files ONLY by their integer "id" from the manifest. Never invent IDs or paths.
    3. Keep folder hierarchy shallow (1-2 levels, max 3) with clear, human-friendly names (no leading dots, no "..", no leading slash).
    4. Reuse existing subfolders from "existingSubfolders" when they already fit well.
    5. Only set "newName" if "allowRenames" is true AND the filename is genuinely messy; otherwise omit "newName" or set it to null. Never change file extensions.
    6. Leave already-organized, ambiguous, or active files out of "operations" (do not force every file to move).
    7. Never propose deleting any file. "confidence" must be "high", "medium", or "low".
    """

    static func buildPayloadPreview(
        snapshot: OrganizerScanSnapshot,
        configuration: AIConfiguration,
        allowRenames: Bool
    ) -> OrganizerAIPayloadPreview {
        let limited = Array(snapshot.items.prefix(maxItemsPerRequest))
        let omitted = max(0, snapshot.items.count - limited.count)
        let manifestJSON = buildManifestJSON(
            rootName: snapshot.rootURL.lastPathComponent,
            existingSubfolders: Array(snapshot.existingSubfolders.prefix(80)),
            items: limited,
            allowRenames: allowRenames,
            userGoal: configuration.customInstructions
        )
        return OrganizerAIPayloadPreview(
            configuration: configuration,
            rootDisplayName: snapshot.rootURL.lastPathComponent,
            itemCount: limited.count,
            omittedItemCount: omitted,
            allowRenames: allowRenames,
            manifestJSON: manifestJSON,
            estimatedBytes: manifestJSON.utf8.count
        )
    }

    static func buildManifestJSON(
        rootName: String,
        existingSubfolders: [String],
        items: [OrganizerItem],
        allowRenames: Bool,
        userGoal: String
    ) -> String {
        let encodedItems: [[String: Any]] = items.map { item in
            var entry: [String: Any] = [
                "id": item.id,
                "rel": item.relativePath,
                "ext": item.fileExtension,
                "bytes": item.size,
                "kind": item.kind.rawValue
            ]
            if let mod = item.modifiedAt {
                entry["modified"] = dayFormatter.string(from: mod)
            }
            return entry
        }
        var payload: [String: Any] = [
            "folderName": rootName,
            "existingSubfolders": existingSubfolders,
            "allowRenames": allowRenames,
            "items": encodedItems
        ]
        let trimmedGoal = userGoal.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedGoal.isEmpty {
            payload["userPreferences"] = String(trimmedGoal.prefix(500))
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    static func generatePlan(
        snapshot: OrganizerScanSnapshot,
        configuration: AIConfiguration,
        allowRenames: Bool,
        ignoreList: [String],
        session: URLSession? = nil
    ) async throws -> OrganizerPlan {
        let preview = buildPayloadPreview(snapshot: snapshot, configuration: configuration, allowRenames: allowRenames)
        let userPrompt = "Organize the files described in this metadata-only manifest:\n\n" + preview.manifestJSON

        let completion = try await AIClient.completeJSON(
            configuration: configuration,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            session: session
        )
        return try validateAndBuildPlan(
            jsonText: completion.jsonText,
            snapshot: snapshot,
            allowRenames: allowRenames,
            sourceLabel: "AI · \(completion.modelUsed)",
            ignoreList: ignoreList,
            promptTokens: completion.promptTokens,
            completionTokens: completion.completionTokens
        )
    }

    /// Parses AI JSON output and enforces every Purr safety invariant in Swift.
    static func validateAndBuildPlan(
        jsonText: String,
        snapshot: OrganizerScanSnapshot,
        allowRenames: Bool,
        sourceLabel: String,
        ignoreList: [String] = [],
        promptTokens: Int? = nil,
        completionTokens: Int? = nil
    ) throws -> OrganizerPlan {
        guard let data = jsonText.data(using: .utf8),
              let rootObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIClientError.invalidJSON(L("Response was not a JSON object."))
        }
        guard let rawOps = rootObj["operations"] as? [[String: Any]] else {
            throw AIClientError.invalidJSON(L("Missing \"operations\" array."))
        }

        let summaryText = (rootObj["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let itemMap = Dictionary(uniqueKeysWithValues: snapshot.items.map { ($0.id, $0) })
        let rootCanon = FileSafety.canonicalPath(snapshot.rootURL.path)
        var reservedLower = OrganizerOfflinePlanner.existingRelativePaths(in: snapshot)
        var seenIDs = Set<Int>()
        var operations: [OrganizerOperation] = []
        var rejectedReasons: [String] = []

        for raw in rawOps {
            guard let id = parseIntID(raw["id"]) else {
                rejectedReasons.append(L("Ignored entry without a valid file ID."))
                continue
            }
            guard let item = itemMap[id] else {
                rejectedReasons.append(L("Ignored unknown file ID #%d.", id))
                continue
            }
            guard seenIDs.insert(id).inserted else {
                rejectedReasons.append(L("Ignored duplicate suggestion for %@.", item.name))
                continue
            }
            if OrganizerSafety.isIgnored(item.url, ignoreList: ignoreList) {
                rejectedReasons.append(L("Ignored %@ because it is on your ignore list.", item.name))
                continue
            }

            let rawFolder = (raw["targetFolder"] as? String) ?? ""
            guard let cleanFolder = OrganizerSafety.sanitizeTargetFolder(rawFolder) else {
                rejectedReasons.append(L("Blocked unsafe destination folder \"%@\" for %@.", rawFolder, item.name))
                continue
            }

            var targetName = item.name
            if allowRenames, let proposedName = raw["newName"] as? String, !proposedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let safeName = OrganizerSafety.sanitizeFileName(proposedName, originalName: item.name) {
                    targetName = safeName
                } else {
                    rejectedReasons.append(L("Kept original filename for %@ (proposed rename was unsafe).", item.name))
                }
            }

            let initialRel = cleanFolder.isEmpty ? targetName : "\(cleanFolder)/\(targetName)"
            if initialRel.lowercased() == item.relativePath.lowercased() {
                continue
            }

            let uniqueName = OrganizerOfflinePlanner.resolveUniqueName(
                desiredName: targetName,
                targetFolder: cleanFolder,
                root: snapshot.rootURL,
                reservedLower: &reservedLower,
                sourceRelativeLower: item.relativePath.lowercased()
            )
            let destRel = cleanFolder.isEmpty ? uniqueName : "\(cleanFolder)/\(uniqueName)"
            if destRel.lowercased() == item.relativePath.lowercased() {
                continue
            }
            let destURL = snapshot.rootURL.appendingPathComponent(destRel).standardizedFileURL
            let destCanon = FileSafety.canonicalPathPreservingLastComponent(destURL.path)
            guard FileSafety.isInsideCaseInsensitive(destCanon, root: rootCanon),
                  destCanon.lowercased() != rootCanon.lowercased() else {
                rejectedReasons.append(L("Blocked destination outside chosen folder for %@.", item.name))
                continue
            }

            let confidenceRaw = (raw["confidence"] as? String)?.lowercased() ?? "medium"
            let badge: OrganizerPlanSource
            switch confidenceRaw {
            case "high": badge = .aiHigh
            case "low": badge = .aiLow
            default: badge = .aiMedium
            }
            let reason = ((raw["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : String($0.prefix(140)) }
                ?? L("Grouped into %@", cleanFolder.isEmpty ? L("Root folder") : cleanFolder)

            operations.append(OrganizerOperation(
                id: "\(item.id)|\(destRel)",
                itemID: item.id,
                sourceURL: item.url,
                sourceRelativePath: item.relativePath,
                destinationURL: destURL,
                destinationRelativePath: destRel,
                targetFolderRelative: cleanFolder,
                originalName: item.name,
                targetName: uniqueName,
                size: item.size,
                kind: item.kind,
                fingerprint: item.fingerprint,
                reason: reason,
                sourceBadge: badge
            ))
        }

        let newFolders = OrganizerOfflinePlanner.computeNewFolders(for: operations, root: snapshot.rootURL)
        let unchanged = max(0, snapshot.items.count - operations.count)
        let summary = (summaryText?.isEmpty == false ? summaryText! : nil)
            ?? L("Proposed %d moves across %d folders.", operations.count, Set(operations.map(\.targetFolderRelative)).count)

        return OrganizerPlan(
            rootURL: snapshot.rootURL,
            generatedAt: Date(),
            sourceLabel: sourceLabel,
            isAIGenerated: true,
            summary: summary,
            operations: operations,
            unchangedCount: unchanged,
            rejectedAICount: rejectedReasons.count,
            rejectedAIReasons: rejectedReasons,
            newFolders: newFolders,
            promptTokens: promptTokens,
            completionTokens: completionTokens
        )
    }

    private static func parseIntID(_ value: Any?) -> Int? {
        if let intVal = value as? Int { return intVal }
        if let numVal = value as? NSNumber { return numVal.intValue }
        if let strVal = value as? String { return Int(strVal.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }
}

// MARK: - Safe Move Executor & Reversible Undo

enum OrganizerExecutor {
    static func apply(
        operations: [OrganizerOperation],
        rootURL: URL,
        sourceLabel: String,
        ignoreList: [String] = []
    ) -> (outcome: OperationOutcome, batch: OrganizerBatch?) {
        let fm = FileManager.default
        let rootStd = rootURL.standardizedFileURL
        if let refusal = OrganizerSafety.validateRoot(rootStd, ignoreList: ignoreList) {
            return (
                OperationOutcome(title: L("Organize blocked"), message: refusal, results: [], bytes: 0),
                nil
            )
        }

        let rootCanon = FileSafety.canonicalPath(rootStd.path)
        var results: [ItemResult] = []
        var completedMoves: [OrganizerCompletedMove] = []
        var createdDirectories: [String] = []
        var createdDirectorySet = Set<String>()

        for op in operations {
            let sourceURL = op.sourceURL.standardizedFileURL
            let destURL = op.destinationURL.standardizedFileURL
            let sourceCanon = FileSafety.canonicalPathPreservingLastComponent(sourceURL.path)
            let destCanon = FileSafety.canonicalPathPreservingLastComponent(destURL.path)

            // Re-validate containment, symlink, ignore list and live fingerprint before touching disk.
            guard FileSafety.isInsideCaseInsensitive(sourceCanon, root: rootCanon),
                  FileSafety.isInsideCaseInsensitive(destCanon, root: rootCanon),
                  sourceCanon.lowercased() != rootCanon.lowercased(),
                  destCanon.lowercased() != rootCanon.lowercased() else {
                results.append(ItemResult(path: sourceURL.path, name: op.originalName, category: .largeFile, success: false, skipped: true, message: L("Outside chosen folder"), bytes: 0))
                continue
            }
            if OrganizerSafety.isIgnored(sourceURL, ignoreList: ignoreList) {
                results.append(ItemResult(path: sourceURL.path, name: op.originalName, category: .largeFile, success: false, skipped: true, message: L("This folder is on the ignore list."), bytes: 0))
                continue
            }
            let info = FileSafety.lstatInfo(sourceURL)
            guard info.exists else {
                results.append(ItemResult(path: sourceURL.path, name: op.originalName, category: .largeFile, success: false, skipped: true, message: L("Already gone"), bytes: 0))
                continue
            }
            if info.isSymlink {
                results.append(ItemResult(path: sourceURL.path, name: op.originalName, category: .largeFile, success: false, skipped: true, message: L("Symbolic links are left untouched."), bytes: 0))
                continue
            }
            guard let liveFP = FileSafety.fingerprint(of: sourceURL),
                  liveFP.size == op.fingerprint.size,
                  (op.fingerprint.modified == nil || liveFP.modified == nil || abs(op.fingerprint.modified!.timeIntervalSince(liveFP.modified!)) <= 0.5) else {
                results.append(ItemResult(path: sourceURL.path, name: op.originalName, category: .largeFile, success: false, skipped: true, message: L("Changed since scan"), bytes: 0))
                continue
            }
            if FileSafety.existsIncludingSymlink(destURL) {
                results.append(ItemResult(path: sourceURL.path, name: op.originalName, category: .largeFile, success: false, skipped: true, message: L("A file already exists at the destination."), bytes: 0))
                continue
            }

            // Create missing intermediate destination folders and record each newly created one for Undo.
            if !op.targetFolderRelative.isEmpty {
                let segments = op.targetFolderRelative.split(separator: "/").map(String.init)
                var running = ""
                var createFailed: Error?
                for segment in segments {
                    running = running.isEmpty ? segment : "\(running)/\(segment)"
                    let dirURL = rootStd.appendingPathComponent(running, isDirectory: true)
                    if !fm.fileExists(atPath: dirURL.path) {
                        do {
                            try fm.createDirectory(at: dirURL, withIntermediateDirectories: false)
                            if createdDirectorySet.insert(running.lowercased()).inserted {
                                createdDirectories.append(running)
                            }
                        } catch {
                            createFailed = error
                            break
                        }
                    }
                }
                if let createFailed {
                    results.append(ItemResult(path: sourceURL.path, name: op.originalName, category: .largeFile, success: false, message: createFailed.localizedDescription, bytes: 0))
                    continue
                }
            }

            do {
                try fm.moveItem(at: sourceURL, to: destURL)
                let postFP = FileSafety.fingerprint(of: destURL) ?? liveFP
                completedMoves.append(OrganizerCompletedMove(
                    originalRelativePath: op.sourceRelativePath,
                    destinationRelativePath: op.destinationRelativePath,
                    size: op.size,
                    movedFingerprint: postFP
                ))
                results.append(ItemResult(
                    path: destURL.path,
                    name: op.originalName,
                    category: .largeFile,
                    success: true,
                    message: op.destinationRelativePath,
                    bytes: op.size
                ))
            } catch {
                results.append(ItemResult(path: sourceURL.path, name: op.originalName, category: .largeFile, success: false, message: error.localizedDescription, bytes: 0))
            }
        }

        // If no files moved successfully, clean up any empty directories we just created.
        if completedMoves.isEmpty && !createdDirectories.isEmpty {
            for relDir in createdDirectories.sorted(by: { $0.count > $1.count }) {
                let dirURL = rootStd.appendingPathComponent(relDir, isDirectory: true)
                if let contents = try? fm.contentsOfDirectory(atPath: dirURL.path), contents.isEmpty {
                    try? fm.removeItem(at: dirURL)
                }
            }
            createdDirectories.removeAll()
        }

        let movedCount = completedMoves.count
        let outcome = OperationOutcome(
            title: L("Folder organized"),
            message: movedCount == 1
                ? L("1 file was moved. You can undo this batch from Undo History.")
                : L("%d files were moved. You can undo this batch from Undo History.", movedCount),
            results: results,
            bytes: completedMoves.reduce(0) { $0 + $1.size }
        )

        let batch: OrganizerBatch? = completedMoves.isEmpty ? nil : OrganizerBatch(
            id: UUID(),
            appliedAt: Date(),
            rootPath: rootStd.path,
            sourceLabel: sourceLabel,
            moves: completedMoves,
            createdDirectories: createdDirectories,
            undoneAt: nil,
            undoSummary: nil
        )
        return (outcome, batch)
    }

    static func undo(
        batch: OrganizerBatch,
        ignoreList: [String] = []
    ) -> (outcome: OperationOutcome, fullyUndone: Bool) {
        let fm = FileManager.default
        let rootStd = batch.rootURL.standardizedFileURL
        guard FileSafety.isDirectory(rootStd) else {
            return (
                OperationOutcome(title: L("Undo failed"), message: L("The original folder is no longer available."), results: [], bytes: 0),
                false
            )
        }
        let rootCanon = FileSafety.canonicalPath(rootStd.path)
        var results: [ItemResult] = []

        for move in batch.moves.reversed() {
            let currentURL = rootStd.appendingPathComponent(move.destinationRelativePath).standardizedFileURL
            let originalURL = rootStd.appendingPathComponent(move.originalRelativePath).standardizedFileURL
            let currentCanon = FileSafety.canonicalPathPreservingLastComponent(currentURL.path)
            let originalCanon = FileSafety.canonicalPathPreservingLastComponent(originalURL.path)
            let name = originalURL.lastPathComponent

            guard FileSafety.isInsideCaseInsensitive(currentCanon, root: rootCanon),
                  FileSafety.isInsideCaseInsensitive(originalCanon, root: rootCanon) else {
                results.append(ItemResult(path: currentURL.path, name: name, category: .largeFile, success: false, skipped: true, message: L("Outside chosen folder"), bytes: 0))
                continue
            }
            if OrganizerSafety.isIgnored(currentURL, ignoreList: ignoreList) {
                results.append(ItemResult(path: currentURL.path, name: name, category: .largeFile, success: false, skipped: true, message: L("This folder is on the ignore list."), bytes: 0))
                continue
            }
            let info = FileSafety.lstatInfo(currentURL)
            guard info.exists else {
                results.append(ItemResult(path: currentURL.path, name: name, category: .largeFile, success: false, skipped: true, message: L("File is no longer at its organized location."), bytes: 0))
                continue
            }
            if info.isSymlink {
                results.append(ItemResult(path: currentURL.path, name: name, category: .largeFile, success: false, skipped: true, message: L("Symbolic links are left untouched."), bytes: 0))
                continue
            }
            if FileSafety.existsIncludingSymlink(originalURL) {
                results.append(ItemResult(path: currentURL.path, name: name, category: .largeFile, success: false, skipped: true, message: L("Another file now exists at the original path."), bytes: 0))
                continue
            }

            do {
                let parent = originalURL.deletingLastPathComponent()
                if !fm.fileExists(atPath: parent.path) {
                    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                }
                try fm.moveItem(at: currentURL, to: originalURL)
                results.append(ItemResult(path: originalURL.path, name: name, category: .largeFile, success: true, message: move.originalRelativePath, bytes: move.size))
            } catch {
                results.append(ItemResult(path: currentURL.path, name: name, category: .largeFile, success: false, message: error.localizedDescription, bytes: 0))
            }
        }

        // Remove only directories Purr created, deepest-first, if they are now empty
        // (ignoring only a Finder .DS_Store file inside an otherwise-empty created folder).
        let sortedCreated = batch.createdDirectories.sorted { a, b in
            let depthA = a.split(separator: "/").count
            let depthB = b.split(separator: "/").count
            if depthA != depthB { return depthA > depthB }
            return a.count > b.count
        }
        for relDir in sortedCreated {
            let dirURL = rootStd.appendingPathComponent(relDir, isDirectory: true).standardizedFileURL
            let dirCanon = FileSafety.canonicalPathPreservingLastComponent(dirURL.path)
            guard FileSafety.isInsideCaseInsensitive(dirCanon, root: rootCanon),
                  dirCanon.lowercased() != rootCanon.lowercased(),
                  FileSafety.lstatInfo(dirURL).isDirectory else { continue }
            guard let contents = try? fm.contentsOfDirectory(atPath: dirURL.path) else { continue }
            if contents.isEmpty {
                try? fm.removeItem(at: dirURL)
            } else if contents == [".DS_Store"] {
                let dsStore = dirURL.appendingPathComponent(".DS_Store")
                if !FileSafety.isSymbolicLink(dsStore) {
                    try? fm.removeItem(at: dsStore)
                    try? fm.removeItem(at: dirURL)
                }
            }
        }

        let restored = results.filter(\.success).count
        let fullyUndone = restored == batch.moves.count
        let outcome = OperationOutcome(
            title: L("Organize undone"),
            message: restored == 1
                ? L("1 file was moved back to its original location.")
                : L("%d files were moved back to their original locations.", restored),
            results: results,
            bytes: results.filter(\.success).reduce(0) { $0 + $1.bytes }
        )
        return (outcome, fullyUndone)
    }
}
