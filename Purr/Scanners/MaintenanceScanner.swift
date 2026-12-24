import Foundation
import AppKit

enum MaintenanceScanner {
    struct Options: Sendable {
        var includeLeftovers = true
        var includeAliases = true
        var includeLaunchAgents = true
        var includeBrokenPreferences = true
        var deepScan = false
        var extraAppRoots: [URL] = []
        var installedBundleIDsOverride: Set<String>? = nil
    }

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

        if options.includeAliases {
            progress(ScanProgress(fraction: 0.15, message: L("Looking for %@…", L("Broken aliases"))))
            items += scanAliases(ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
        }
        if cancelled() { return finish(started: started, items: items, skipped: skipped, notes: notes) }

        if options.includeLaunchAgents {
            progress(ScanProgress(fraction: 0.45, message: L("Looking for %@…", L("Invalid startup agents"))))
            items += scanLaunchAgents(ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
        }
        if cancelled() { return finish(started: started, items: items, skipped: skipped, notes: notes) }

        if options.includeBrokenPreferences {
            progress(ScanProgress(fraction: 0.55, message: L("Looking for %@…", L("Broken preferences"))))
            items += scanBrokenPreferences(ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
        }
        if cancelled() { return finish(started: started, items: items, skipped: skipped, notes: notes) }

        if options.includeLeftovers {
            progress(ScanProgress(fraction: 0.65, message: L("Looking for %@…", L("Confirmed leftovers"))))
            items += scanLeftovers(
                options: options,
                ignoreList: ignoreList,
                skipped: &skipped,
                cancelled: cancelled
            )
        }

        notes.append(L("Repair covers your broken aliases, damaged preferences, invalid personal LaunchAgents and confirmed leftovers. System files, live preferences and security settings are never changed."))
        if options.deepScan {
            notes.append(L("Deep scan is on. Single-location leftovers and matching app-name folders are listed for manual review and are never selected automatically."))
        } else if items.contains(where: { $0.category == .leftover && $0.isInformational }) {
            notes.append(L("Only one leftover location was found, so this stays informational."))
        }
        return finish(started: started, items: items, skipped: skipped, notes: notes)
    }

    private static func finish(started: Date, items: [ScanItem], skipped: [SkippedItem], notes: [String]) -> ScanReport {
        var seen = Set<String>()
        let unique = items.filter { seen.insert($0.id).inserted }
        return ScanReport(scannedAt: Date(), items: unique, skipped: skipped, notes: notes, duration: Date().timeIntervalSince(started))
    }

    private static var scanRoots: [URL] {
        ["Desktop", "Documents", "Downloads", "Applications", "Movies", "Music", "Pictures"].map {
            AppPaths.home.appendingPathComponent($0, isDirectory: true)
        }
    }

    // MARK: Aliases / symlinks

    static func scanAliases(
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        var items: [ScanItem] = []
        var permissionSkips: [SkippedItem] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey, .contentModificationDateKey, .fileSizeKey, .totalFileAllocatedSizeKey]
        for root in scanRoots {
            guard FileManager.default.fileExists(atPath: root.path) else { continue }
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles],
                errorHandler: { url, error in
                    guard !FileSafety.isMissingFileError(error) else { return true }
                    permissionSkips.append(SkippedItem(
                        path: PathDisplay.short(url.path),
                        reason: DiskCleanupScanner.permissionReason(error),
                        category: .brokenAlias,
                        unreadable: FileSafety.isPermissionError(error)
                    ))
                    return true
                }
            ) else { continue }
            let skippedHeavyDirs: Set<String> = [
                ".git", "node_modules", "DerivedData", ".build", ".build-release",
                "target", ".venv", "venv", "__pycache__", "Pods", ".Trash", "bower_components"
            ]
            var visited = 0
            for case let url as URL in enumerator {
                if cancelled() || visited > 50_000 { return items }
                visited += 1
                if enumerator.level > 6 {
                    enumerator.skipDescendants()
                    continue
                }
                let values = try? url.resourceValues(forKeys: Set(keys))
                let linkInfo = FileSafety.lstatInfo(url)
                if values?.isDirectory == true && !linkInfo.isSymlink {
                    if DiskCleanupScanner.isIgnored(url, ignoreList) {
                        enumerator.skipDescendants()
                        skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .brokenAlias))
                        continue
                    }
                    let name = url.lastPathComponent
                    if skippedHeavyDirs.contains(name) || name.hasSuffix(".app") || name.hasSuffix(".bundle") || name.hasSuffix(".framework") || name.hasSuffix(".photoslibrary") || name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace") {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                let isSymlink = linkInfo.isSymlink
                let isAlias = !isSymlink && (values?.isAliasFile ?? false)
                guard isSymlink || isAlias else { continue }
                if DiskCleanupScanner.isIgnored(url, ignoreList) {
                    skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .brokenAlias))
                    continue
                }

                var broken = false
                var unmountedVolume = false
                var evidence: [String] = []
                if isSymlink {
                    let target = (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) ?? "—"
                    broken = !FileManager.default.fileExists(atPath: url.resolvingSymlinksInPath().path)
                    if broken && Self.pointsToUnmountedVolume(target) {
                        unmountedVolume = true
                        evidence.append(L("This link points to a volume that is not currently mounted, so Purr keeps it informational."))
                        evidence.append(L("Target: %@", target))
                    } else {
                        evidence.append(L("This symbolic link points to a target that no longer exists."))
                        evidence.append(L("Target: %@", target))
                    }
                } else {
                    if let target = try? URL(resolvingAliasFileAt: url, options: [.withoutUI]) {
                        broken = !FileManager.default.fileExists(atPath: target.path)
                        if broken && Self.pointsToUnmountedVolume(target.path) {
                            unmountedVolume = true
                            evidence.append(L("This link points to a volume that is not currently mounted, so Purr keeps it informational."))
                            evidence.append(L("Target: %@", PathDisplay.short(target.path)))
                        } else {
                            evidence.append(L("This alias points to a target that no longer exists."))
                            evidence.append(L("Target: %@", PathDisplay.short(target.path)))
                        }
                    } else {
                        broken = true
                        if Self.aliasPointsToUnmountedVolume(url) {
                            unmountedVolume = true
                            evidence.append(L("This link points to a volume that is not currently mounted, so Purr keeps it informational."))
                        } else {
                            evidence.append(L("This alias points to a target that no longer exists."))
                        }
                    }
                }
                guard broken else { continue }
                guard let fingerprint = FileSafety.fingerprint(of: url) else { continue }
                items.append(ScanItem.make(
                    url: url,
                    category: .brokenAlias,
                    size: fingerprint.size,
                    fingerprint: fingerprint,
                    location: PathDisplay.short(url.deletingLastPathComponent().path),
                    detail: evidence.first,
                    evidence: evidence,
                    informational: unmountedVolume,
                    scope: .maintenance
                ))
            }
        }
        skipped.append(contentsOf: permissionSkips)
        return items
    }

    static func pointsToUnmountedVolume(_ targetPath: String) -> Bool {
        let prefix = "/Volumes/"
        guard targetPath.hasPrefix(prefix) else { return false }
        let remainder = targetPath.dropFirst(prefix.count)
        guard let volumeName = remainder.split(separator: "/").first, !volumeName.isEmpty else { return false }
        let volumeRoot = "/Volumes/" + volumeName
        return !FileManager.default.fileExists(atPath: volumeRoot)
    }

    private static func aliasPointsToUnmountedVolume(_ aliasURL: URL) -> Bool {
        guard let bookmark = try? URL.bookmarkData(withContentsOf: aliasURL),
              let values = URL.resourceValues(forKeys: [.volumeNameKey, .volumeIsInternalKey], fromBookmarkData: bookmark) else {
            return false
        }
        if values.volumeIsInternal == false {
            if let volName = values.volumeName, !volName.isEmpty {
                return !FileManager.default.fileExists(atPath: "/Volumes/" + volName)
            }
            return true
        }
        return false
    }

    private static func listChildren(of root: URL, category: ItemCategory, skipped: inout [SkippedItem]) -> [URL] {
        switch FileSafety.childrenReportingErrors(of: root) {
        case .success(let urls):
            return urls
        case .failure(let error):
            if !FileSafety.isMissingFileError(error) {
                skipped.append(SkippedItem(
                    path: PathDisplay.short(root.path),
                    reason: DiskCleanupScanner.permissionReason(error),
                    category: category,
                    unreadable: true
                ))
            }
            return []
        }
    }

    // MARK: Broken preferences

    private static let excludedPreferenceNames: Set<String> = [
        "loginwindow.plist",
        "pbs.plist",
        "MobileMeAccounts.plist",
        "ContextStoreAgent.plist",
        "Knowledge-agent.plist",
        "com.fettle.app.plist",
    ]

    /// Builds a property list from each file and asks whether it is valid. Unreadable or invalid files are reported, never
    /// silently deleted.
    static func scanBrokenPreferences(
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        var items: [ScanItem] = []
        let root = AppPaths.preferences
        var examined = 0
        for url in listChildren(of: root, category: .brokenPreference, skipped: &skipped) {
            if cancelled() { break }
            guard url.pathExtension.lowercased() == "plist" else { continue }

            let name = url.lastPathComponent
            // System-managed preferences and Purr's own preferences are never Purr's to judge.
            if name.hasPrefix("com.apple.") || name.hasPrefix(".GlobalPreferences") || excludedPreferenceNames.contains(name) { continue }
            let info = FileSafety.lstatInfo(url)
            if info.isSymlink || info.isDirectory { continue }
            if examined >= Rules.Preferences.maxFilesPerScan { break }
            examined += 1

            if DiskCleanupScanner.isIgnored(url, ignoreList) {
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .brokenPreference))
                continue
            }
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                let nsError = error as NSError
                let isPerm = nsError.code == NSFileReadNoPermissionError || nsError.code == 257 || (nsError.domain == NSPOSIXErrorDomain && (nsError.code == Int(EACCES) || nsError.code == Int(EPERM)))
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: isPerm ? L("Permission denied") : nsError.localizedDescription, category: .brokenPreference, unreadable: isPerm))
                continue
            }
            var valid = false
            if !data.isEmpty {
                do {
                    _ = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                    valid = true
                } catch {
                    valid = false
                }
            }
            guard !valid else { continue }
            guard let fingerprint = FileSafety.fingerprint(of: url), !fingerprint.isDirectory else { continue }

            let detail = data.isEmpty
                ? L("This preference file is empty, so its app cannot read any settings from it.")
                : L("This preference file is not a valid property list.")
            items.append(ScanItem.make(
                url: url,
                category: .brokenPreference,
                size: fingerprint.size,
                fingerprint: fingerprint,
                location: PathDisplay.short(root.path),
                detail: detail,
                evidence: [detail, L("Unreadable property lists are treated as broken; repair moves this file to the Trash.")],
                appName: name.hasSuffix(".plist") ? String(name.dropLast(6)) : name,
                scope: .maintenance
            ))
        }
        return items
    }

    // MARK: LaunchAgents

    static func scanLaunchAgents(
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        var items: [ScanItem] = []
        let root = AppPaths.launchAgents
        for url in listChildren(of: root, category: .invalidLaunchAgent, skipped: &skipped) {
            if cancelled() { break }
            guard url.pathExtension.lowercased() == "plist" else { continue }
            let linkInfo = FileSafety.lstatInfo(url)
            if linkInfo.isSymlink {
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("Symbolic links"), category: .invalidLaunchAgent))
                continue
            }
            if linkInfo.isDirectory { continue }
            if DiskCleanupScanner.isIgnored(url, ignoreList) {
                skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .invalidLaunchAgent))
                continue
            }
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                let isPerm = FileSafety.isPermissionError(error)
                skipped.append(SkippedItem(
                    path: PathDisplay.short(url.path),
                    reason: DiskCleanupScanner.permissionReason(error),
                    category: .invalidLaunchAgent,
                    unreadable: isPerm
                ))
                continue
            }
            var dictionary: [String: Any]?
            do {
                let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                dictionary = plist as? [String: Any]
            } catch {
                dictionary = nil
            }
            guard let dictionary else {
                if let fingerprint = FileSafety.fingerprint(of: url) {
                    items.append(ScanItem.make(
                        url: url,
                        category: .invalidLaunchAgent,
                        size: fingerprint.size,
                        fingerprint: fingerprint,
                        location: PathDisplay.short(root.path),
                        detail: L("The definition could not be read, so Purr leaves it informational."),
                        evidence: [L("The definition could not be read, so Purr leaves it informational.")],
                        informational: true,
                        scope: .maintenance
                    ))
                }
                continue
            }
            let label = (dictionary["Label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let workingDirectory = (dictionary["WorkingDirectory"] as? String)
            let bundleProgram = (dictionary["BundleProgram"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let program = (dictionary["Program"] as? String)
                ?? ((dictionary["ProgramArguments"] as? [String])?.first)
            var evidence: [String] = []
            var invalid = false
            var informational = false
            if label.isEmpty {
                invalid = true
                evidence.append(L("This startup agent has no valid Label."))
            }
            if let program, !program.isEmpty {
                // Expand tilde before checking whether the path is absolute; a
                // relative Program is joined to WorkingDirectory (also expanded).
                // A missing path is broken unless an installed app owns it.
                var candidate = (program as NSString).expandingTildeInPath
                var programPathValid = true
                if !candidate.hasPrefix("/") {
                    if let workingDirectory, !workingDirectory.isEmpty {
                        let expandedWD = (workingDirectory as NSString).expandingTildeInPath
                        candidate = (expandedWD as NSString).appendingPathComponent(candidate)
                    } else {
                        invalid = true
                        programPathValid = false
                        evidence.append(L("The program path is not absolute and there is no WorkingDirectory: %@", program))
                    }
                }
                if programPathValid {
                    let resolved = URL(fileURLWithPath: candidate).standardizedFileURL.path
                    if !FileManager.default.fileExists(atPath: resolved) {
                        // Missing is broken unless the path belongs to an
                        // installed app.
                        if let bundle = enclosingAppBundle(resolved), FileManager.default.fileExists(atPath: bundle.path) {
                            informational = true
                            evidence.append(L("The program is missing, but the path belongs to an installed app, so Purr leaves it alone."))
                            evidence.append(L("Program: %@", resolved))
                        } else {
                            invalid = true
                            evidence.append(L("This startup agent points to a program that no longer exists."))
                            evidence.append(L("Program: %@", resolved))
                        }
                    }
                    // An existing path is not broken, even when it is not
                    // executable.
                }
            } else if let bundleProgram, !bundleProgram.isEmpty {
                // SMAppService LaunchAgents resolve BundleProgram relative to
                // the owning app bundle rather than using Program / ProgramArguments.
            } else {
                // No program path at all is broken.
                invalid = true
                evidence.append(L("No program path was declared, so this startup agent cannot start."))
            }
            guard invalid || informational else { continue }
            guard let fingerprint = FileSafety.fingerprint(of: url) else { continue }
            var item = ScanItem.make(
                url: url,
                category: .invalidLaunchAgent,
                size: fingerprint.size,
                fingerprint: fingerprint,
                location: PathDisplay.short(root.path),
                detail: evidence.first,
                evidence: evidence,
                informational: informational,
                scope: .maintenance
            )
            item.appName = label.isEmpty ? url.deletingPathExtension().lastPathComponent : label
            items.append(item)
        }
        return items
    }

    static func enclosingAppBundle(_ path: String) -> URL? {
        guard let marker = path.range(of: Rules.LaunchAgent.appOwnedMarker) else { return nil }
        return URL(fileURLWithPath: String(path[..<marker.lowerBound]) + ".app")
    }

    // MARK: Leftovers

    static func scanLeftovers(
        options: Options,
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        var leftovers: [String: [URL]] = [:]
        var buildOnlyMatches: [String: URL] = [:]
        let locations: [(url: URL, normalizer: (String) -> String?)] = [
            (AppPaths.caches, { name in name }),
            (AppPaths.logs, { name in name }),
            (AppPaths.preferences, { name in name.hasSuffix(".plist") ? String(name.dropLast(6)) : nil }),
            (AppPaths.applicationSupport, { name in name }),
            (AppPaths.savedState, { name in name.hasSuffix(".savedState") ? String(name.dropLast(11)) : nil }),
            (AppPaths.containers, { name in name }),
            (AppPaths.webKit, { name in name }),
            (AppPaths.httpStorages, { name in name }),
            // Extra per-bundle roots (see `Rules.Leftovers`).
            (AppPaths.library.appendingPathComponent("Preferences/SDMHelpData/Other", isDirectory: true), { name in name }),
            (AppPaths.applicationSupport.appendingPathComponent("Adobe/AIR/ELS", isDirectory: true), { name in name }),
        ]

        let installedRaw = options.installedBundleIDsOverride ?? installedBundleIDs(extraRoots: options.extraAppRoots)
        let installed = Set(installedRaw.map { $0.lowercased() })
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() })
        let ownID = (Bundle.main.bundleIdentifier ?? "com.fettle.app").lowercased()

        for (root, normalizer) in locations {
            guard FileManager.default.fileExists(atPath: root.path) else { continue }
            for url in listChildren(of: root, category: .leftover, skipped: &skipped) {
                if cancelled() { break }
                if AppPaths.isLegacySelfTestPreference(url) { continue }
                let name = url.lastPathComponent
                guard let identifier = normalizer(name),
                      FileSafety.isBundleIdentifierLike(identifier),
                      !FileSafety.isAppleIdentifier(identifier),
                      identifier.lowercased() != ownID else { continue }
                if DiskCleanupScanner.blocksIgnored(url, ignoreList) {
                    skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .leftover))
                    continue
                }
                if FileSafety.isSymbolicLink(url) { continue }
                let lowerID = identifier.lowercased()
                if installed.contains(lowerID) || running.contains(lowerID) { continue }
                // Apps in subfolders or other places are found through LaunchServices.
                let registeredApps = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier)
                if !registeredApps.isEmpty {
                    if options.deepScan, registeredApps.allSatisfy({ isBuildArtifactApp($0) }) {
                        buildOnlyMatches[identifier] = registeredApps[0]
                    } else {
                        continue
                    }
                }
                // Keep vendor infrastructure (updaters, helpers, keystone) out of
                // confirmed cleanup, and do not call something a leftover when
                // another app from the same vendor is still installed.
                let vendorPrefix = lowerID.split(separator: ".").prefix(2).joined(separator: ".")
                if installed.contains(where: { $0.hasPrefix(vendorPrefix + ".") }) || running.contains(where: { $0.hasPrefix(vendorPrefix + ".") }) { continue }
                leftovers[identifier, default: []].append(url)
            }
        }

        var items: [ScanItem] = []
        var unownedTokens = Set<String>()
        for (identifier, urls) in leftovers.sorted(by: { $0.key < $1.key }) {
            if cancelled() { break }
            let lower = identifier.lowercased()
            let helperLike = ["updater", "update", "helper", "keystone", "crashpad", "xpc", "daemon", "agent", "launcher"].contains { lower.contains($0) }
            let buildOnlyURL = buildOnlyMatches[identifier]
            let confirmed = urls.count >= 2 && !helperLike && buildOnlyURL == nil
            let isDeepCandidate = options.deepScan && !confirmed && !helperLike
            if !helperLike {
                unownedTokens.formUnion(appTokens(fromBundleID: identifier))
            }
            for url in urls {
                if cancelled() { break }
                guard let fingerprint = FileSafety.fingerprint(of: url) else { continue }
                var evidence: [String] = []
                let primaryDetail: String
                if confirmed {
                    primaryDetail = L("No installed app claims bundle identifier %@, and matching leftovers appear in %d places.", identifier, urls.count)
                } else if helperLike && urls.count >= 2 {
                    primaryDetail = L("This identifier looks like a shared helper or updater, so Purr keeps it informational.")
                } else if isDeepCandidate {
                    if let buildOnlyURL {
                        primaryDetail = L("Only found in a build or archive folder: %@", PathDisplay.short(buildOnlyURL.path))
                    } else {
                        primaryDetail = L("Only one leftover location was found. Deep scan lets you review and move it to the Trash manually.")
                    }
                } else {
                    primaryDetail = L("Only one leftover location was found, so this stays informational.")
                }
                evidence.append(primaryDetail)
                if let other = urls.first(where: { $0 != url }) {
                    evidence.append(L("Also found: %@", PathDisplay.short(other.path)))
                }
                let canonicalURL = FileSafety.canonicalPathPreservingLastComponent(url.path)
                let isAppData = FileSafety.isInside(canonicalURL, root: FileSafety.canonicalPath(AppPaths.containers.path))
                    || FileSafety.isInside(canonicalURL, root: FileSafety.canonicalPath(AppPaths.applicationSupport.path))
                items.append(ScanItem.make(
                    url: url,
                    category: .leftover,
                    size: fingerprint.size,
                    fingerprint: fingerprint,
                    location: PathDisplay.short(url.deletingLastPathComponent().path),
                    detail: primaryDetail,
                    evidence: evidence,
                    bundleID: identifier,
                    appName: identifier,
                    informational: !confirmed && !isDeepCandidate,
                    isDeepScanCandidate: isDeepCandidate,
                    isAppData: isAppData,
                    scope: .maintenance
                ))
            }
        }

        if options.deepScan && !cancelled() {
            items += scanPlainNameLeftovers(
                options: options,
                installedIDs: installed,
                runningIDs: running,
                unownedBundleTokens: unownedTokens,
                ignoreList: ignoreList,
                skipped: &skipped,
                cancelled: cancelled
            )
        }
        return items
    }

    /// Deep scan only: checks whether a LaunchServices hit is merely a local dev
    /// build, archive, or Trash copy rather than an installed app.
    static func isBuildArtifactApp(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path.lowercased()
        let markers = [
            "/deriveddata/", "/dist/", "/build/", "/.build/", "/.build-release/",
            "/target/", "/node_modules/", "/.trash/", "/archives/", "/intermediates.noindex/"
        ]
        return markers.contains { path.contains($0) }
    }

    private static let genericBundleTokens: Set<String> = [
        "com", "org", "net", "io", "app", "local", "dev", "co", "me", "ai",
        "de", "nl", "uk", "eu", "fr", "jp", "ca", "au", "mac", "macos", "osx",
        "desktop", "client", "helper", "agent", "daemon", "updater", "update",
        "launcher", "service", "services", "core", "kit", "lib", "sdk", "cli",
        "tool", "tools", "test", "tests", "selftest", "uiverify", "followup",
        "cache", "full", "overview", "beta", "alpha", "pro", "lite", "free",
        "studio", "sync", "cloud", "web", "mobile", "ios", "data", "prefs",
        "settings", "config", "software", "apps", "inc", "ltd", "labs", "tech",
        "probe", "verify", "audit", "demo", "sandbox", "sand", "binarycookies"
    ]

    /// Extracts meaningful lowercase app tokens (length >= 4) from a reverse-DNS
    /// identifier, excluding generic TLDs and infrastructure words.
    static func appTokens(fromBundleID identifier: String) -> Set<String> {
        let parts = identifier.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        var tokens = Set<String>()
        for part in parts where part.count >= 4 && !genericBundleTokens.contains(part) {
            if part.allSatisfy(\.isNumber) { continue }
            tokens.insert(part)
        }
        return tokens
    }

    /// Plain folder/plist names belonging to macOS, Apple services, Purr itself,
    /// or common shared developer/CLI runtimes that have no `.app` bundle.
    private static let protectedPlainNames: Set<String> = [
        // macOS & Apple built-in directories and daemons
        "accounts", "addressbook", "animoji", "apple", "application support", "appstore",
        "askpermission", "assistant", "audiocomponents", "baseband", "bird", "bluetooth",
        "caches", "calendars", "callhistorydb", "callhistorytransactions", "categories",
        "certificates", "cloudd", "clouddocs", "cloudkit", "contacts", "controlcenter",
        "coredata", "coremedia", "coreservices", "coresimulator", "crashreporter",
        "datadetectors", "desktop", "diagnosticreports", "differentialprivacy", "diskimages",
        "dock", "facetime", "familycircle", "familycircled", "purr", "purrsync",
        "fileprovider", "finder", "fontcollections", "fonts", "gamecenter", "geoservices",
        "group containers", "helpviewer", "homeenergyd", "homekit", "icdd", "icloud",
        "identityservices", "imessage", "inputmethods", "intelligenceflow", "itunes",
        "keyboard", "keyboardservices", "keychains", "knowledge", "launchagents",
        "locationaccessstored", "locationd", "loginwindow", "logs", "mail", "maps",
        "mediaanalysis", "mediaservices", "messages", "metadata", "mobilemeaccounts",
        "mobilesync", "music", "network", "networkserviceproxy", "news", "notes",
        "notificationcenter", "passes", "passkit", "pbs", "personalizationportrait",
        "photoanalysisd", "photos", "podcasts", "preferences", "preview", "printers",
        "privacy", "privacypreservingmeasurement", "proactiveeventtracker", "pushkit",
        "quicklook", "reminders", "safari", "sandbox", "saved application state",
        "screensavers", "security", "services", "sesstorage", "shared", "sharing",
        "shortcuts", "sidecar", "siri", "sirittsservice", "sound", "speech", "spotlight",
        "stocks", "stocks2", "suggestions", "syncservices", "system", "systempreferences",
        "systemsettings", "temporaryitems", "timemachine", "tips", "trial", "tv",
        "ubiquity", "voice", "voicememos", "weather", "webkit", "widgets", "windowmanager",
        "workflow", "xprotect",
        // Common shared developer/CLI runtimes & non-bundle tools
        "adobe", "android", "anthropic", "arduino", "aws", "azure", "blender", "brew",
        "bun", "capacitor", "cargo", "cef", "chromium", "claude", "cocoapods", "code",
        "codex", "colima", "composer", "conda", "cursor", "dart", "deno", "docker",
        "dotnet", "dropbox", "electron", "epic", "firebase", "firefox", "flutter",
        "gcloud", "gemini", "gh", "git", "github", "gnupg", "go", "golang", "google",
        "gpg", "gradle", "homebrew", "java", "jetbrains", "jupyter", "kicad", "kotlin",
        "kube", "kubectl", "llvm", "maestro", "maven", "microsoft", "miniconda",
        "mozilla", "nix", "node", "nodejs", "npm", "nvm", "ollama", "onedrive",
        "openai", "openjdk", "openssl", "openvpn", "persistentlocalhost", "pip", "pnpm",
        "podman", "poetry", "postgres", "postgresql", "psresourceget", "pyenv", "python",
        "rbenv", "reactnative", "ruby", "rust", "rustup", "sbt", "sdkman", "ssh",
        "steam", "swift", "swiftpm", "synology", "tailscale", "terraform", "texlive",
        "tmux", "unity", "unreal", "uv", "vim", "virtualenv", "vitest", "vscode",
        "wireguard", "xcode", "yarn", "zsh"
    ]

    private static func normalizePlainName(_ name: String) -> String {
        String(name.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private static func installedAppNameTokens(
        options: Options,
        installedIDs: Set<String>,
        runningIDs: Set<String>
    ) -> Set<String> {
        var tokens = Set<String>()
        for id in installedIDs.union(runningIDs) {
            tokens.formUnion(appTokens(fromBundleID: id))
        }
        var roots: [URL]
        if let override = ProcessInfo.processInfo.environment["PURR_APPS_ROOT"], !override.isEmpty {
            roots = [URL(fileURLWithPath: override, isDirectory: true)]
        } else {
            roots = [
                URL(fileURLWithPath: "/Applications"),
                URL(fileURLWithPath: "/System/Applications"),
                AppPaths.applications
            ]
        }
        roots += options.extraAppRoots

        func recordAppName(_ raw: String) {
            let trimmed = raw.hasSuffix(".app") ? String(raw.dropLast(4)) : raw
            let compact = normalizePlainName(trimmed)
            if compact.count >= 3 { tokens.insert(compact) }
            let words = trimmed.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            if let first = words.first, first.count >= 4 { tokens.insert(first) }
        }

        if options.installedBundleIDsOverride == nil {
            for root in roots {
                for url in FileSafety.children(of: root) {
                    if url.pathExtension.lowercased() == "app" {
                        recordAppName(url.lastPathComponent)
                        if let info = FileSafety.appBundleInfo(at: url) {
                            recordAppName(info.name)
                            tokens.formUnion(appTokens(fromBundleID: info.id))
                        }
                    } else if FileSafety.isDirectory(url) && !FileSafety.isSymbolicLink(url) {
                        for child in FileSafety.children(of: url) where child.pathExtension.lowercased() == "app" {
                            recordAppName(child.lastPathComponent)
                            if let info = FileSafety.appBundleInfo(at: child) {
                                recordAppName(info.name)
                                tokens.formUnion(appTokens(fromBundleID: info.id))
                            }
                        }
                    }
                }
            }
        }
        for app in NSWorkspace.shared.runningApplications {
            if let name = app.localizedName { recordAppName(name) }
            if let url = app.bundleURL { recordAppName(url.lastPathComponent) }
        }
        if let ownName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String {
            recordAppName(ownName)
        }
        return tokens
    }

    /// Deep scan only: surfaces plain app-name folders/plists (not reverse-DNS
    /// bundle IDs) only when they either appear in >= 2 standard Library folders
    /// OR corroborate an unowned bundle ID's app token. Never surfaces macOS
    /// daemons, shared CLI runtimes, or names matching any installed/running app.
    private static func scanPlainNameLeftovers(
        options: Options,
        installedIDs: Set<String>,
        runningIDs: Set<String>,
        unownedBundleTokens: Set<String>,
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        let ownedTokens = installedAppNameTokens(options: options, installedIDs: installedIDs, runningIDs: runningIDs)
        let dirRoots = [
            AppPaths.applicationSupport,
            AppPaths.caches,
            AppPaths.httpStorages,
            AppPaths.logs
        ]

        var byKey: [String: (display: String, dirs: [URL], plists: [URL])] = [:]

        func isSafePlainCandidate(_ rawName: String, key: String) -> Bool {
            guard !rawName.isEmpty, !rawName.hasPrefix("."), !rawName.hasPrefix("@") else { return false }
            guard !FileSafety.isBundleIdentifierLike(rawName), !FileSafety.isAppleIdentifier(rawName) else { return false }
            guard key.count >= 4, !key.allSatisfy(\.isNumber) else { return false }
            let lower = rawName.lowercased()
            if lower.contains("helper") || lower.contains("crashpad") || lower.contains("updater")
                || lower.contains("telemetry") || lower.contains("daemon") || lower.contains("agent") {
                return false
            }
            if protectedPlainNames.contains(lower) || protectedPlainNames.contains(key) { return false }
            if lower.hasPrefix("purr") || key.hasPrefix("purr") { return false }
            if ownedTokens.contains(key) { return false }
            // Also protect versioned/suffixed variants of installed apps (e.g. CleanMyMac_5, Antigravity IDE).
            if ownedTokens.contains(where: { token in
                token.count >= 5 && (key.hasPrefix(token) || token.hasPrefix(key))
            }) {
                return false
            }
            return true
        }

        for root in dirRoots {
            guard FileManager.default.fileExists(atPath: root.path) else { continue }
            for url in listChildren(of: root, category: .leftover, skipped: &skipped) {
                if cancelled() { return [] }
                guard FileSafety.isDirectory(url), !FileSafety.isSymbolicLink(url) else { continue }
                let name = url.lastPathComponent
                let key = normalizePlainName(name)
                guard isSafePlainCandidate(name, key: key) else { continue }
                guard FileSafety.isPathAllowed(url, scope: .maintenance) else { continue }
                if DiskCleanupScanner.blocksIgnored(url, ignoreList) {
                    skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .leftover))
                    continue
                }
                var entry = byKey[key] ?? (display: name, dirs: [], plists: [])
                entry.dirs.append(url)
                byKey[key] = entry
            }
        }

        // Plain-name plists in ~/Library/Preferences are only attached when a
        // matching plain-name directory already exists in one of the folder roots.
        if FileManager.default.fileExists(atPath: AppPaths.preferences.path) {
            for url in listChildren(of: AppPaths.preferences, category: .leftover, skipped: &skipped) {
                if cancelled() { return [] }
                let fileName = url.lastPathComponent
                guard fileName.hasSuffix(".plist"), !FileSafety.isSymbolicLink(url) else { continue }
                let stem = String(fileName.dropLast(6))
                let key = normalizePlainName(stem)
                guard var entry = byKey[key] else { continue }
                guard FileSafety.isPathAllowed(url, scope: .maintenance) else { continue }
                if DiskCleanupScanner.blocksIgnored(url, ignoreList) {
                    skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("This folder is on the ignore list."), category: .leftover))
                    continue
                }
                entry.plists.append(url)
                byKey[key] = entry
            }
        }

        var items: [ScanItem] = []
        for (key, entry) in byKey.sorted(by: { $0.key < $1.key }) {
            if cancelled() { break }
            let allURLs = entry.dirs + entry.plists
            let multiLocation = allURLs.count >= 2
            let corroboratedByBundle = unownedBundleTokens.contains(key)
            guard multiLocation || corroboratedByBundle else { continue }
            for url in allURLs {
                if cancelled() { break }
                guard let fingerprint = FileSafety.fingerprint(of: url) else { continue }
                let primaryDetail: String
                if multiLocation {
                    primaryDetail = L("No installed app matches \"%@\", and matching folders appear in %d places. Review carefully before moving to the Trash.", entry.display, allURLs.count)
                } else {
                    primaryDetail = L("Matches an unowned app identifier and no installed app claims \"%@\". Review carefully before moving to the Trash.", entry.display)
                }
                var evidence = [primaryDetail]
                if let other = allURLs.first(where: { $0 != url }) {
                    evidence.append(L("Also found: %@", PathDisplay.short(other.path)))
                }
                let canonicalURL = FileSafety.canonicalPathPreservingLastComponent(url.path)
                let isAppData = FileSafety.isInside(canonicalURL, root: FileSafety.canonicalPath(AppPaths.applicationSupport.path))
                items.append(ScanItem.make(
                    url: url,
                    category: .leftover,
                    size: fingerprint.size,
                    fingerprint: fingerprint,
                    location: PathDisplay.short(url.deletingLastPathComponent().path),
                    detail: primaryDetail,
                    evidence: evidence,
                    appName: entry.display,
                    informational: false,
                    isDeepScanCandidate: true,
                    isAppData: isAppData,
                    scope: .maintenance
                ))
            }
        }
        return items
    }

    static func installedBundleIDs(extraRoots: [URL]) -> Set<String> {
        var roots: [URL]
        if let override = ProcessInfo.processInfo.environment["PURR_APPS_ROOT"], !override.isEmpty {
            roots = [URL(fileURLWithPath: override, isDirectory: true)]
        } else {
            roots = [URL(fileURLWithPath: "/Applications"), AppPaths.applications]
        }
        roots += extraRoots
        var ids = Set<String>()
        for root in roots {
            for url in FileSafety.children(of: root) {
                if url.pathExtension.lowercased() == "app" {
                    if let info = FileSafety.appBundleInfo(at: url) {
                        ids.insert(info.id)
                    }
                } else if FileSafety.isDirectory(url) && !FileSafety.isSymbolicLink(url) {
                    // Check one level of subfolders (e.g. /Applications/Utilities or vendor suites).
                    for child in FileSafety.children(of: url) where child.pathExtension.lowercased() == "app" {
                        if let info = FileSafety.appBundleInfo(at: child) {
                            ids.insert(info.id)
                        }
                    }
                }
            }
        }
        // Running apps count as installed wherever they live. Apps stored
        // elsewhere are checked per identifier through LaunchServices in scan.
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier { ids.insert(id) }
        }
        return ids
    }
}
